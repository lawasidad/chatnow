import "dart:convert";
import "package:flutter/material.dart";
import "package:http/http.dart" as http;
import "package:socket_io_client/socket_io_client.dart" as IO;

/// Backend URL (HTTPS)
const String baseUrl = "https://chatnow-api.onrender.com";

void main() {
  runApp(const MaterialApp(
    title: "chatNOW",
    debugShowCheckedModeBanner: false,
    home: LoginPage(),
  ));
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final c = TextEditingController();
  bool loading = false;

  Future<void> login() async {
    final name = c.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text("ناو بنووسە")));
      return;
    }
    setState(() => loading = true);
    try {
      final r = await http.post(
        Uri.parse("$baseUrl/auth/login"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"display_name": name}),
      );
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body);
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) =>
                UsersPage(userId: d["user_id"], name: d["display_name"]),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Login failed (${r.statusCode})")),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Network error: $e")));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext ctx) => Scaffold(
        appBar: AppBar(title: const Text("chatNOW - Login")),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            TextField(
              controller: c,
              decoration: const InputDecoration(labelText: "Display name"),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: loading ? null : login,
              child: Text(loading ? "..." : "Continue"),
            ),
          ]),
        ),
      );
}

class UsersPage extends StatefulWidget {
  final int userId;
  final String name;
  const UsersPage({super.key, required this.userId, required this.name});
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  List users = [];

  Future<void> load() async {
    try {
      final r = await http.get(Uri.parse("$baseUrl/users"));
      if (r.statusCode == 200) {
        final arr = jsonDecode(r.body) as List;
        setState(() {
          users = arr.where((u) => u["id"] != widget.userId).toList();
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Load users failed (${r.statusCode})")),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Network error: $e")));
    }
  }

  Future<void> startConv(int otherId) async {
    try {
      final r = await http.post(
        Uri.parse("$baseUrl/conversations"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "my_user_id": widget.userId,
          "other_user_id": otherId,
        }),
      );
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body);
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                ChatPage(userId: widget.userId, convId: d["conversation_id"]),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Start conversation failed")),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Network error: $e")));
    }
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(title: Text("Hi ${widget.name}")),
        body: ListView.separated(
          itemCount: users.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final u = users[i];
            return ListTile(
              title: Text(u["displayName"]),
              subtitle: Text("id: ${u["id"]}"),
              onTap: () => startConv(u["id"]),
            );
          },
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final t = TextEditingController();
            await showDialog(
              context: c,
              builder: (_) => AlertDialog(
                title: const Text("Add dummy user"),
                content: TextField(controller: t),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c),
                    child: const Text("Cancel"),
                  ),
                  FilledButton(
                    onPressed: () async {
                      final name = t.text.trim();
                      if (name.isEmpty) return;
                      await http.post(
                        Uri.parse("$baseUrl/auth/login"),
                        headers: {"Content-Type": "application/json"},
                        body: jsonEncode({"display_name": name}),
                      );
                      if (!mounted) return;
                      Navigator.pop(c);
                      load();
                    },
                    child: const Text("Add"),
                  ),
                ],
              ),
            );
          },
          child: const Icon(Icons.person_add),
        ),
      );
}

class ChatPage extends StatefulWidget {
  final int userId;
  final int convId;
  const ChatPage({super.key, required this.userId, required this.convId});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late IO.Socket sock;
  final input = TextEditingController();
  final List<Map<String, dynamic>> msgs = [];

  Future<void> loadHistory() async {
    try {
      final r = await http.get(
        Uri.parse("$baseUrl/conversations/${widget.convId}/messages"),
      );
      if (r.statusCode == 200) {
        final arr = jsonDecode(r.body) as List;
        setState(() {
          msgs
            ..clear()
            ..addAll(arr.map((e) => Map<String, dynamic>.from(e)));
        });
      }
    } catch (_) {}
  }

  void connect() {
    sock = IO.io(
      baseUrl,
      <String, dynamic>{
        "path": "/ws",
        "transports": ["websocket"],
        "auth": {"user_id": widget.userId},
      },
    );
    sock.onConnect((_) {
      sock.emit("conv.join", {"conversation_id": widget.convId});
    });
    sock.on("msg.new", (d) {
      setState(() => msgs.add(Map<String, dynamic>.from(d)));
    });
  }

  void send() {
    final body = input.text.trim();
    if (body.isEmpty) return;
    sock.emit("msg.send", {
      "temp_id": DateTime.now().millisecondsSinceEpoch.toString(),
      "conversation_id": widget.convId,
      "body": body,
    });
    input.clear();
  }

  @override
  void initState() {
    super.initState();
    loadHistory();
    connect();
  }

  @override
  void dispose() {
    sock.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(title: Text("chatNOW #${widget.convId}")),
        body: Column(
          children: [
            Expanded(
              child: ListView.builder(
                itemCount: msgs.length,
                itemBuilder: (_, i) {
                  final m = msgs[i];
                  final mine = m["sender_id"] == widget.userId;
                  return Align(
                    alignment:
                        mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.all(6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: mine
                            ? Colors.blue.shade100
                            : Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(m["body"] ?? ""),
                          const SizedBox(height: 4),
                          Text(
                            m["created_at"] ?? "",
                            style: const TextStyle(
                              fontSize: 10,
                              color: Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: input,
                      decoration:
                          const InputDecoration(hintText: "message..."),
                      onSubmitted: (_) => send(),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.send), onPressed: send),
                ],
              ),
            ),
          ],
        ),
      );
}

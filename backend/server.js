import express from "express";
import cors from "cors";
import http from "http";
import { Server } from "socket.io";

const app = express();
app.use(cors());
app.use(express.json());

// Health route (بۆ تاقیکردن)
app.get("/", (_req, res) => {
  res.json({ ok: true, service: "chatNOW-api", time: new Date().toISOString() });
});

let nextUserId=1, nextConvId=1, nextMsgId=1;
const users=[], conversations=[];

function findOrCreateDm(a,b){
  const [x,y]=a<b?[a,b]:[b,a];
  let c=conversations.find(c=>c.members.length===2 && c.members.includes(x) && c.members.includes(y));
  if(!c){ c={id:nextConvId++,members:[x,y],messages:[]}; conversations.push(c); }
  return c;
}

app.post("/auth/login",(req,res)=>{
  const name=(req.body?.display_name||"").trim();
  if(!name) return res.status(400).json({error:"display_name required"});
  const u={id:nextUserId++, displayName:name}; users.push(u);
  res.json({user_id:u.id, display_name:u.displayName});
});
app.get("/users",(_req,res)=>res.json(users));
app.post("/conversations",(req,res)=>{
  const me=users.find(u=>u.id==req.body?.my_user_id);
  const other=users.find(u=>u.id==req.body?.other_user_id);
  if(!me||!other) return res.status(400).json({error:"bad users"});
  const c=findOrCreateDm(me.id, other.id);
  res.json({conversation_id:c.id, members:c.members});
});
app.get("/conversations/:id/messages",(req,res)=>{
  const c=conversations.find(x=>x.id==req.params.id);
  if(!c) return res.status(404).json({error:"not found"});
  res.json(c.messages);
});

const server=http.createServer(app);
const io=new Server(server,{path:"/ws", cors:{origin:"*"}});
io.on("connection",(sock)=>{
  const uid=Number(sock.handshake.auth?.user_id);
  if(!uid){ sock.emit("error",{error:"user_id required"}); return sock.disconnect(); }
  sock.data.userId=uid;

  sock.on("conv.join",({conversation_id})=> sock.join(`conv:${conversation_id}`));
  sock.on("msg.send",(dto)=>{
    const { temp_id, conversation_id, body } = dto||{};
    const c=conversations.find(x=>x.id==conversation_id);
    if(!c||!body) return;
    const msg={ id:nextMsgId++, conversation_id:c.id, sender_id:sock.data.userId, body:String(body), created_at:new Date().toISOString() };
    c.messages.push(msg);
    sock.emit("msg.ack",{ temp_id, message_id:msg.id, created_at:msg.created_at });
    io.to(`conv:${c.id}`).emit("msg.new", msg);
  });
});

const PORT=process.env.PORT||3000;
server.listen(PORT,()=>console.log(`API on http://localhost:${PORT} (ws /ws)`));

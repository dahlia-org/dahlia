import { chmod, lstat, unlink } from "node:fs/promises";
import { createServer, type Socket } from "node:net";
import { join } from "node:path";

export type Connection={signal:AbortSignal;send:(line:string)=>void};
type Responder=(message:string,write:boolean,connection:Connection)=>Promise<string|undefined>;

async function serve(socket:Socket,respond:Responder,workspace?:string) {
  socket.setEncoding("utf8");
  const controller=new AbortController();
  const abort=()=>controller.abort();
  socket.once("end",abort).once("close",abort);
  const connection={signal:controller.signal,send(line:string) {
    if (controller.signal.aborted || socket.destroyed) return;
    if (socket.writableLength+Buffer.byteLength(line)>8_388_608) { socket.destroy(); return; }
    socket.write(line+"\n");
  }};
  let pending=0;
  let buffer = "", mode = "";
  for await (const chunk of socket) {
    buffer += chunk;
    let end:number;
    while ((end=buffer.indexOf("\n"))>=0) {
      if (end>1_048_576 || socket.destroyed) return socket.destroy();
      const line = buffer.slice(0,end).trim();
      buffer = buffer.slice(end+1);
      if (!mode) {
        const [access,scope,extra]=line.split(" ");
        if ((access!=="read" && access!=="write") || extra!==undefined || scope!==undefined && scope!==workspace) return socket.destroy();
        mode=access;
      } else if (line) {
        if (++pending>32) return socket.destroy();
        void respond(line,mode==="write",connection).then(reply=>{
          pending--;
          if (reply) connection.send(reply);
        }).catch(()=>socket.destroy());
      }
    }
    if (buffer.length>1_048_576) return socket.destroy();
  }
}

export async function listenLocal(root:string, respond:Responder, workspace?:string) {
  const path = join(root,"mcp.sock");
  const directory = await lstat(root);
  if (!directory.isDirectory() || directory.uid !== process.getuid?.() || directory.mode & 0o077 || Buffer.byteLength(path)>103) {
    throw new Error("Local MCP requires a short, private data directory");
  }
  try {
    if (!(await lstat(path)).isSocket()) throw new Error("Not a socket");
    await unlink(path);
  } catch (error) { if ((error as NodeJS.ErrnoException).code!=="ENOENT") throw error; }
  const clients = new Set<Socket>();
  const server = createServer(socket=>{
    clients.add(socket);
    socket.on("close",()=>clients.delete(socket));
    socket.on("error",()=>socket.destroy());
    void serve(socket,respond,workspace).catch(()=>socket.destroy());
  });
  server.maxConnections = 12;
  await new Promise<void>((resolve,reject)=>server.once("error",reject).listen(path,resolve));
  try { await chmod(path,0o600); } catch (error) { server.close(); throw error; }
  return ()=>{
    for (const socket of clients) socket.destroy();
    server.close();
  };
}

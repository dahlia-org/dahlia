import { mkdtemp, realpath, rm } from "node:fs/promises";
import { isAbsolute, join } from "node:path";
import type { WebOperation } from "../contract/web-access";

export type WebCall = (name:WebOperation, args:object, validate:()=>void) => Promise<string>;
export type OpenWebWorker = (entry:string, signal:AbortSignal) => Promise<WebCall>;
const unavailable = "Web ツールを実行できません。設定と接続を確認してください。";
const missingNode = "Web ツールには Node.js が必要です。インストールして Dahlia を再起動してください。";

export async function webNode(signal:AbortSignal) {
  try {
    const path = [process.env.PATH,"/opt/homebrew/bin","/usr/local/bin","/usr/bin","/bin"].filter(Boolean).join(":");
    const command = Bun.which("node",{PATH:path});
    if (!command || !isAbsolute(command)) throw new Error();
    const child = Bun.spawn([command,"--print","process.execPath"],{
      cwd:"/",env:{PATH:path,HOME:process.env.HOME},signal,timeout:5000,stdin:"ignore",stdout:"pipe",stderr:"ignore",
    });
    const [status,stdout] = await Promise.all([child.exited,new Response(child.stdout).text()]);
    if (status !== 0 || !isAbsolute(stdout.trim())) throw new Error();
    return await realpath(stdout.trim());
  } catch { throw new Error(missingNode); }
}

function serviceError() { return new Error(unavailable); }

type Launch = {bun:string; client:()=>Promise<string>; profile:string; directory:string};

export function webWorker({bun,client,profile,directory}:Launch):OpenWebWorker {
  return async (entry,signal) => {
    signal.throwIfAborted();
    const [node,agent,script] = await Promise.all([webNode(signal),realpath(directory),client()]);
    signal.throwIfAborted();
    const scratch = await mkdtemp(join(agent,"web-access-runtime-"));
    const ready = Promise.withResolvers<void>();
    let pending:ReturnType<typeof Promise.withResolvers<string>> | undefined;
    const start = () => Bun.spawn([bun,"--no-install",script],{
      cwd:scratch,env:{HOME:scratch,TMPDIR:scratch,PATH:"/usr/bin:/bin"},serialization:"json",
      stdin:new Blob([JSON.stringify({node,agent,entry,profile,scratch})]),stdout:"ignore",stderr:"ignore",
      ipc(message:{ready?:boolean; text?:string}) {
        if (message.ready) ready.resolve();
        else if (typeof message.text === "string") pending?.resolve(message.text);
        else pending?.reject(serviceError());
      },
    });
    let child:ReturnType<typeof start>;
    try { signal.throwIfAborted(); child = start(); }
    catch { await rm(scratch,{recursive:true,force:true}); throw serviceError(); }
    let stopped = false;
    function stop() {
      if (stopped) return;
      stopped = true;
      ready.reject(serviceError());
      pending?.reject(serviceError());
      if (child.exitCode === null) child.kill();
    }
    signal.addEventListener("abort",stop,{once:true});
    void child.exited.then(async () => {
      signal.removeEventListener("abort",stop);
      stop();
      await rm(scratch,{recursive:true,force:true});
    }).catch(() => {});
    const timeout = setTimeout(stop,15_000);
    try { await ready.promise; } finally { clearTimeout(timeout); }
    return async (name,args,validate) => {
      if (stopped || pending) throw serviceError();
      validate();
      signal.throwIfAborted();
      pending = Promise.withResolvers<string>();
      const timer = setTimeout(stop,40_000);
      try {
        child.send({name,args});
        return await pending.promise;
      } finally { pending = undefined; clearTimeout(timer); }
    };
  };
}

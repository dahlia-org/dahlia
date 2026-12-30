import { CString, dlopen, JSCallback, type Pointer } from "bun:ffi";
import { resolve } from "node:path";

export function configureWindowControls(window: Pointer, quit:()=>void) {
  const bridge = dlopen(resolve("libDahliaWindow.dylib"), {
    configureWindowControls: {args:["ptr","function"], returns:"void"},
    chooseExportPath:{args:["ptr","i32","function"],returns:"void"},
    freeExportPath:{args:["ptr"],returns:"void"},
    cancelExportPath:{args:[],returns:"void"},
    confirmWindowQuit: {args:["ptr","cstring","cstring","cstring","cstring","function"],returns:"void"},
  });
  const callback=new JSCallback(quit,{args:[],returns:"void",threadsafe:true});
  bridge.symbols.configureWindowControls(window,callback.ptr);
  let choosing=false;
  let quitAfterPicker=false;
  const utf8=(value:string)=>Buffer.from(value+"\0");
  return {
    close:()=>callback.close(),
    get choosing(){return choosing;},
    holdForPicker() {
      if (!choosing) return false;
      if (!quitAfterPicker) bridge.symbols.cancelExportPath();
      quitAfterPicker=true;
      return true;
    },
    async choosePath(kind:"directory"|"oauth",signal?:AbortSignal) {
      signal?.throwIfAborted();
      if (choosing) return [];
      const result=Promise.withResolvers<string[]>();
      const answer=new JSCallback((path:Pointer|null)=>{
        try { result.resolve(path && !quitAfterPicker ? [new CString(path).toString()] : []); }
        catch (error) { result.reject(error); }
        finally { if (path) bridge.symbols.freeExportPath(path); }
      },{args:["ptr"],returns:"void",threadsafe:true});
      choosing=true;
      const cancel=()=>bridge.symbols.cancelExportPath();
      try {
        bridge.symbols.chooseExportPath(window,kind==="oauth" ? 1 : 0,answer.ptr);
        signal?.addEventListener("abort",cancel);
        return await result.promise;
      } finally {
        signal?.removeEventListener("abort",cancel);
        answer.close();
        choosing=false;
        if (quitAfterPicker) {
          quitAfterPicker=false;
          quit();
        }
      }
    },
    async confirmQuit(title:string,message:string,stop:string,cancel:string) {
      const result=Promise.withResolvers<boolean>();
      const answer=new JSCallback((confirmed:number)=>result.resolve(confirmed===1),
        {args:["i32"],returns:"void",threadsafe:true});
      try {
        bridge.symbols.confirmWindowQuit(window,utf8(title),utf8(message),utf8(stop),utf8(cancel),answer.ptr);
        return await result.promise;
      } finally { answer.close(); }
    },
  };
}

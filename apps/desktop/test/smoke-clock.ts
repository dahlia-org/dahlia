export function smokeClockOffset(now:number) {
  return new Date(now).setHours(12,0,0,0)-now;
}

export function installSmokeClock(offset:number) {
  const original=Date;
  globalThis.Date=new Proxy(original,{
    construct(target,args,newTarget) {
      return Reflect.construct(target,args.length ? args : [target.now()+offset],newTarget);
    },
    get(target,key) {
      return key==="now" ? ()=>target.now()+offset : Reflect.get(target,key);
    },
    apply(target) {return new target(target.now()+offset).toString();},
  });
}

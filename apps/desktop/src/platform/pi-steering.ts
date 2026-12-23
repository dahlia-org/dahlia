import type { RegisterSteering, Steer } from "../contract/provider";

type Pending = {
  sequence:number; consumed:()=>void; resolve:(value:boolean)=>void; reject:(reason:unknown)=>void;
};

export class PiSteering {
  private pending?:Pending;
  private sequence=0;
  private ready=false;
  private ended=false;

  constructor(private register:RegisterSteering, private send:(message:object)=>void) {}

  private submit:Steer=(input,consumed)=>{
    if (this.pending || this.ended) return Promise.resolve(false);
    return new Promise<boolean>((resolve,reject)=>{
      const sequence=++this.sequence;
      this.pending={sequence,consumed,resolve,reject};
      try { this.send({steer:sequence,...input}); }
      catch (reason) { this.pending=undefined; reject(reason); }
    });
  };

  receive(event:{steering?:unknown;sequence?:unknown}) {
    if (event.steering==="ready" && !this.ready) {
      this.ready=true;
      this.register(this.submit);
      return true;
    }
    const pending=this.pending;
    if (!pending || event.sequence!==pending.sequence || (event.steering!=="consumed" && event.steering!=="declined")) return false;
    this.pending=undefined;
    try {
      if (event.steering==="consumed") pending.consumed();
      pending.resolve(event.steering==="consumed");
    } catch (reason) {
      pending.reject(reason);
      throw reason;
    }
    return true;
  }

  end(completed:boolean) {
    this.ended=true;
    if (completed) this.pending?.resolve(false);
    else this.pending?.reject(new Error("追加指示の受け付けを確認できません。履歴を確認してください。"));
    this.pending=undefined;
  }
}

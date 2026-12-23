type Project = {project:string;title:string;command:string;preview?:string};

export class AgentPreviews {
  private windows=new Map<string,Bun.FileSink>();
  private closed=false;

  constructor(private helper:string) {}

  hasOpen(agent: string) {
    return Array.from(this.windows.keys()).some(key => key.startsWith(`${agent}/`));
  }

  async launch(key:string,read:()=>Project,approve:(project:Project)=>Promise<boolean>) {
    const project=read();
    const existing=this.windows.get(key);
    if (existing) {
      existing.write("\n");
      await existing.flush();
      return;
    }
    if (!await approve(project) || this.closed || this.windows.has(key)) return;
    const confirmed=read();
    if (JSON.stringify(confirmed)!==JSON.stringify(project)) throw new Error("ビューが変更されました。");
    const child=Bun.spawn([this.helper,"agent-view"],{stdin:"pipe",stdout:"ignore",stderr:"ignore"});
    const input=child.stdin;
    this.windows.set(key,input);
    void child.exited.then(()=>{if (this.windows.get(key)===input) this.windows.delete(key);});
    try {
      input.write(JSON.stringify(confirmed)+"\n");
      await input.flush();
    } catch (error) {
      await input.end();
      throw error;
    }
  }

  close() {
    this.closed=true;
    for (const input of this.windows.values()) void input.end();
    this.windows.clear();
  }
}

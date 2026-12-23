export function reviseMemory(memory:string,response:string) {
  const changes=JSON.parse(response);
  if (!Array.isArray(changes) || changes.length>100) throw new Error("メモリーの差分を確認してください。");
  const lines=memory.split("\n");
  const edits=new Map<number,string>();
  const additions=new Map<number,string[]>();
  for (const {section,before,after} of changes) {
    if (!["Facts","Preferences","Commitments"].includes(section) || before===after ||
        ![before,after].every(value=>typeof value==="string" && (value==="" || value.trim() && !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(value)))) {
      throw new Error("メモリーの差分が不正です。");
    }
    const start=lines.indexOf(`## ${section}`)+1;
    if (!start) throw new Error("見出しが見つかりません。");
    let end=start;
    while (end<lines.length && !lines[end]!.startsWith("#")) end++;
    if (before) {
      const candidates=lines.slice(start,end);
      const index=candidates.indexOf(`- ${before}`);
      if (index<0 || index!==candidates.lastIndexOf(`- ${before}`) || edits.has(index+start)) throw new Error("訂正対象を特定できません。");
      edits.set(index+start,after);
    } else {
      const items=additions.get(end) ?? [];
      if (!lines.slice(start,end).includes(`- ${after}`) && !items.includes(`- ${after}`)) items.push(`- ${after}`);
      additions.set(end,items);
    }
  }
  return lines.flatMap((line,index)=>{
    const edit=edits.get(index);
    const kept=edit===undefined ? [line] : edit ? [`- ${edit}`] : [];
    return kept.concat(additions.get(index+1) ?? []);
  }).join("\n");
}

export const mascots = ["A1","B1","D1","E1","F1","G1","H1","H2","I1","J1","K2","L2","M1","N1","O1","P3","Q1","R3","S2","T1"] as const;
export const avatarColors = ["#b3dbf4","#ffffff","#c9b8e8","#f4c4cf","#f8cfa8","#f6e3a1","#c5dfb5","#b5e3d8","#8fa3b8"] as const;
export type Mascot = typeof mascots[number];
export type AgentAvatar = {avatar:`mascot:${Mascot}`; color:string};

export function agentAvatar(avatar:unknown,color:unknown):AgentAvatar | undefined {
  const id = mascots.find(item=>`mascot:${item}`===avatar);
  if (id && typeof color==="string" && /^#[0-9a-f]{6}$/.test(color)) return {avatar:`mascot:${id}`,color};
}

export function defaultAvatar(id:string):AgentAvatar {
  const index = Number.parseInt(id.replace(/[^a-f\d]/gi,"").slice(-6),16) || 0;
  return {avatar:`mascot:${mascots[index % mascots.length]!}`,color:avatarColors[Math.floor(index/mascots.length) % avatarColors.length]!};
}

export function avatarFor({id,avatar,color}:{id:string; avatar?:unknown; color?:unknown}) {
  return agentAvatar(avatar,color) ?? defaultAvatar(id);
}

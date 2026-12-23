import { useState } from "react";
import { avatarFor, type AgentAvatar as Appearance } from "../../contract/agent-avatar";
import "./avatar.css";

type Profile = Partial<Appearance> & {name:string; id?:string};

export function AgentAvatar({profile}: {profile:Profile}) {
  const {avatar,color} = avatarFor({...profile,id:profile.id ?? ""});
  const mascot = avatar.slice("mascot:".length);
  const [failed,setFailed] = useState<string>();
  return <span aria-hidden className="agent-avatar" data-mascot={mascot} style={{backgroundColor:color}}>
    {failed===mascot ? Array.from(profile.name)[0] || mascot :
      <img src={`./mascots/AgentMascot${mascot}.webp`} alt="" draggable={false} onError={()=>setFailed(mascot)}/>}
  </span>;
}

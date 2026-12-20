import { useEffect, useRef, useState } from "react";
import {Camera} from "lucide-react";
import type {Client, Recording, Shot} from "../contract/api";
import {date, elapsed} from "./time";

function Picture({api,id,shot,number}: {api:Client; id:string; shot:Shot; number:number}) {
  const [expanded,setExpanded] = useState(false);
  const [src,setSrc] = useState("");
  const [error,setError] = useState("");
  const ref = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    let request = 0;
    const observer = new IntersectionObserver(([entry]) => {
      const current = ++request;
      if (!entry?.isIntersecting) { setSrc(""); return; }
      api.image({id,shot:shot.id}).then(url => {
        if (current === request) setSrc(url);
      }).catch(e => { if (current === request) setError(String(e)); });
    });
    observer.observe(ref.current!);
    return () => { request++; observer.disconnect(); };
  }, [api,id,shot.id]);
  return <button ref={ref} className="shot" aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>
    {src ? <img src={src} alt="スクリーンショット"/> : <span>{error || "読み込み中…"}</span>}
    {date(shot.created)}{number > 0 && shot.offsetMs !== null && "　録音 "+number+" · "+elapsed(shot.offsetMs)}
  </button>;
}

export function Screenshots({api,id,shots,recordings}: {api:Client; id:string; shots:Shot[]; recordings:Recording[]}) {
  if (!shots.length) return <div className="empty"><Camera/><b>スクリーンショット</b>
    右上のカメラから範囲を選んで撮影できます。</div>;
  return <div className="shots">{shots.map(shot => <Picture key={shot.id} api={api} id={id} shot={shot}
    number={recordings.findIndex(r=>r.id===shot.recording)+1}/>)}</div>;
}

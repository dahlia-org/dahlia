import { useEffect, useState, type RefObject } from "react";
import type { Client } from "../../contract/api";
import type { Shot } from "../../contract/media";
import { requestError } from "../language";

type Preview = {shot: string; version: number; src?: string; failure?: string};

export function useShotPreview(api: Pick<Client, "image">, id: string, shot: Shot, ref: RefObject<HTMLElement | null>, viewing=false) {
  const [preview, setPreview] = useState<Preview>();
  const [visible,setVisible]=useState(false);
  useEffect(()=>{
    const observer=new IntersectionObserver(([entry])=>setVisible(!!entry?.isIntersecting),{rootMargin:"160px 0px"});
    observer.observe(ref.current!);
    return ()=>observer.disconnect();
  },[ref]);
  const needed=visible || viewing;
  useEffect(() => {
    setPreview(undefined);
    if (!needed) return;
    let active=true;
    const key = {shot:shot.id, version:shot.version};
    api.image({id, ...key}).then(async url => {
      if (!active) return;
      const image = new Image();
      image.src = url;
      await image.decode();
      if (active) setPreview({...key, src:url});
    }).catch(reason => {
      if (active) setPreview({...key, failure:requestError(reason)});
    });
    return () => { active=false; };
  }, [api, id, shot.id, shot.version, needed]);
  return preview?.shot === shot.id && preview.version === shot.version ? preview : undefined;
}

import {Grid2X2,Grid3X3,ListChecks} from "lucide-react";
import {useEffect,useRef,useState,type RefObject} from "react";
import type {Client} from "../../contract/api";
import type {Shot} from "../../contract/media";
import {ConfirmButton} from "../ConfirmButton";
import {requestError,translate} from "../language";
import type {Selection} from "../list-selection";

const widthKey="screenshot-grid-width";
export function thumbnailWidth() {
  try {
    const width=Number(localStorage.getItem(widthKey));
    if (width>=110 && width<=200) return width;
  } catch {}
  return 200;
}

type Props={api:Client; id:string; shots:Shot[]; grid:RefObject<HTMLDivElement|null>; locked:boolean;
  selection?:ReadonlySet<string>; select:(selection?:Selection)=>void; busy:boolean; setBusy:(value:boolean)=>void};

export function GalleryToolbar({api,id,shots,grid,locked,selection,select,busy,setBusy}:Props) {
  const [error,report]=useState("");
  const toggleButton=useRef<HTMLButtonElement>(null);
  const selecting=!!selection;
  useEffect(()=>{
    if (selecting) toggleButton.current?.focus({preventScroll:true});
  },[selecting]);
  const targets=shots.filter(shot=>selection?.has(shot.id));
  const all=targets.length===shots.length;
  function toggle() {
    report("");
    if (!selection && grid.current?.querySelector("[data-unsaved]")) {
      report(translate("画像の編集を保存またはキャンセルしてから選択してください。"));
      return;
    }
    select(selection ? undefined : {ids:[]});
  }
  async function remove() {
    if (busy || locked || !targets.length) return;
    report(""); setBusy(true);
    try {
      await api.deleteShots({id,shots:targets.map(({id,version})=>({id,version}))});
      select();
    } catch (reason) { report(requestError(reason)); }
    finally { setBusy(false); }
  }
  return <div className="gallery-toolbar" data-unsaved={busy || undefined}>
    <label><Grid3X3/><input type="range" min={110} max={200} defaultValue={thumbnailWidth()} aria-label={translate("サムネイルの大きさ")}
      onChange={event=>{
        const width=event.currentTarget.value;
        grid.current?.style.setProperty("--shot-width",`${width}px`);
        try {localStorage.setItem(widthKey,width);} catch {}
      }}/><Grid2X2/></label>
    <div className="gallery-controls">
      {selection && <>
        <span role="status">{translate("{0} 枚中 {1} 枚を選択",shots.length,targets.length)}</span>
        <button disabled={busy} onClick={()=>select({ids:all ? [] : shots.map(shot=>shot.id)})}>{translate(all ? "すべて解除" : "すべて選択")}</button>
        <span className="gallery-delete"><ConfirmButton label={translate("削除")} disabled={busy || locked || !targets.length}
          message={translate("選択した {0} 枚を削除しますか？元画像と認識結果は復元できません。要約とその履歴には説明文だけが残ります。",targets.length)} accept={remove}/></span>
      </>}
      <button ref={toggleButton} disabled={busy || (!selection && locked)} aria-pressed={selecting} onClick={toggle}>
        {!selection && <ListChecks/>}{translate(selection ? "完了" : "選択")}
      </button>
    </div>
    {error && <p role="alert">{error}</p>}
  </div>;
}

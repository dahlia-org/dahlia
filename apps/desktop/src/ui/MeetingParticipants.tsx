import { useRef, useState } from "react";
import { Pencil, Plus, Users, X } from "lucide-react";
import type { Client } from "../contract/api";
import { Participants } from "./calendar/EventDetails";
import { EditorDialog } from "./EditorDialog";
import { translate } from "./language";

type Props = {api:Pick<Client,"organize">; id:string; value:string; notify:(message:string)=>void};

function ParticipantEditor({api,id,value,names,close,notify}:Props & {names:string[]; close:()=>void}) {
  const [initial] = useState(value);
  const [rows,setRows] = useState(()=>(names.length ? names : [""]).map((name,key)=>({key,name})));
  const nextKey = useRef(rows.length);
  const fields = useRef<HTMLDivElement>(null);
  const participants = rows.map(row=>row.name.trim()).filter(Boolean).join("\n");
  const dirty = participants !== initial.split(/\r?\n|、/).map(name=>name.trim()).filter(Boolean).join("\n");
  const stale = initial !== value;

  function add() {
    setRows([...rows,{key:nextKey.current++,name:""}]);
  }
  function remove(index:number) {
    setRows(rows.filter((_,position)=>position!==index));
    const inputs = fields.current?.querySelectorAll("input");
    (inputs?.[index+1] ?? inputs?.[index-1] ?? fields.current?.querySelector(".add-participant"))?.focus();
  }
  async function save() {
    await api.organize({id,participants,expectedParticipants:initial});
    close();
    notify(translate("参加者を保存しました"));
  }
  return <EditorDialog title={translate("参加者を編集")} submit={translate("参加者を保存")} dirty={dirty} close={close}
    save={save} disabled={!dirty || stale} focus="participants">
    <div className="participant-fields" ref={fields} data-setting="participants">
      {rows.map(({key,name},index)=><div key={key}>
        <input name="participants" aria-label={translate("参加者 {0}",index+1)} placeholder={translate("名前またはメールアドレス")}
          autoFocus={index===rows.length-1 && !name} value={name}
          onChange={event=>setRows(rows.map(row=>row.key===key ? {key,name:event.target.value} : row))}
          onKeyDown={event=>{
            if (event.key!=="Enter" || event.nativeEvent.isComposing || event.keyCode===229) return;
            event.preventDefault();
            const next = fields.current?.querySelectorAll("input")[index+1];
            if (next) next.focus(); else if (name.trim()) add();
          }}/>
        <button type="button" className="quiet" aria-label={translate("参加者 {0} を削除",index+1)} onClick={()=>remove(index)}><X/></button>
      </div>)}
      <button type="button" className="quiet add-participant" onClick={add}><Plus/>{translate("参加者を追加")}</button>
    </div>
    {stale && <p role="alert">{translate("別の操作で更新されました。下書きをコピーしてから、最新の内容を開いてください。")}</p>}
  </EditorDialog>;
}

export function MeetingParticipants({linked,...props}:Props & {linked:boolean}) {
  const [editing,setEditing] = useState(false);
  const names = props.value.split(/\r?\n|、/).map(name=>name.trim()).filter(Boolean);
  return <section className="meeting-participants">
    <div className="label-heading">
      <h3><Users/>{translate("参加者")}{!!names.length && <small>{names.length}</small>}</h3>
      <button className="quiet" aria-label={translate(names.length ? "参加者を編集" : "参加者を追加")} onClick={()=>setEditing(true)}>
        {names.length ? <><Pencil/>{translate("編集")}</> : <><Plus/>{translate("追加")}</>}
      </button>
    </div>
    {linked && names.length ? <Participants names={names.join("、")} icon={false}/>
      : names.length ? <ul>{names.map((name,index)=><li key={index}><span aria-hidden>{Array.from(name)[0]}</span><bdi>{name}</bdi></li>)}</ul>
      : <p>{translate("参加者はまだ登録されていません。")}</p>}
    {editing && <ParticipantEditor {...props} names={names} close={()=>setEditing(false)}/>}
  </section>;
}

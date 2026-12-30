import { useState } from "react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { EditorDialog } from "../EditorDialog";
import { translate } from "../language";

type Props={api:Client;agent:Pick<Agent,"id"|"name"|"revision">;close:()=>void;removed:()=>void};

export function AgentRemovalDialog({api,agent,close,removed}:Props) {
  const [trashHome,setTrashHome]=useState(false);
  return <EditorDialog title={translate("「{0}」を削除しますか？",agent.name)}
    submit={translate("Bot を削除")} destructive dirty={false} close={close} save={async()=>{
      await api.removeAgent({id:agent.id,revision:agent.revision,trashHome});
      removed();
    }}>
    <p>{translate("オートメーションとタスクは削除されます。会話は個人チャットの保管済み履歴に残ります。")}</p>
    <label><input type="checkbox" checked={trashHome} onChange={event=>setTrashHome(event.target.checked)}/>
      {translate("ホームフォルダもゴミ箱に移す")}</label>
    <small>{translate("ホームには役割、メモリー、作業ファイルが含まれます。ファイルを戻しても Bot の設定は復元されません。")}</small>
  </EditorDialog>;
}

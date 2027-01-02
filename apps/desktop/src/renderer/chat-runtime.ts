import { Electroview } from "electrobun/view";
import type { ChatWindowAPI } from "../contract/api";
import { viewRequestTimeoutMs } from "../contract/request";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import { blocksReload, focusClickedControls } from "../ui/control-focus";
import "../ui/style.css";

focusClickedControls();

const changes=new EventTarget();
const rpc=Electroview.defineRPC<ChatWindowAPI>({
  maxRequestTime:viewRequestTimeoutMs,
  handlers:{
    requests:{
      canReload:()=>!!document.querySelector(".chat-window .chat") && !blocksReload(),
      canOpenMeeting:()=>!document.querySelector("[data-composing]"),
      prepareReclaim:({key})=>{
        if (document.querySelector<HTMLElement>(".chat-window .chat")?.dataset.chatKey!==key ||
            document.querySelector("dialog[open],[data-composing],[data-chat-busy]")) return false;
        document.body.inert=true;
        return true;
      },
    },
    messages:{appearanceChanged,cancelReclaim:()=>{document.body.inert=false;},changed:detail=>changes.dispatchEvent(new CustomEvent("changed",{detail})),
      newChat:()=>changes.dispatchEvent(new Event("newChat"))},
  },
});
new Electroview({rpc});
void loadAppearance(rpc.request);
export const chatWindowProps={api:rpc.request,changes};

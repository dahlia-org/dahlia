import { Electroview } from "electrobun/view";
import { createRoot } from "react-dom/client";
import type { ChatWindowAPI } from "../contract/api";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import { focusClickedControls } from "../ui/control-focus";
import { ChatWindow } from "../ui/chat/ChatWindow";
import "../ui/style.css";

focusClickedControls();

const changes=new EventTarget();
const rpc=Electroview.defineRPC<ChatWindowAPI>({
  maxRequestTime:300_000,
  handlers:{
    requests:{canReload:()=>!!document.querySelector(".chat-window .chat") &&
      !document.querySelector("dialog[open], [data-unsaved], :focus:is(input,textarea,[contenteditable=true])")},
    messages:{appearanceChanged,changed:detail=>changes.dispatchEvent(new CustomEvent("changed",{detail})),
      newChat:()=>changes.dispatchEvent(new Event("newChat"))},
  },
});
new Electroview({rpc});
void loadAppearance(rpc.request);
createRoot(document.getElementById("root")!).render(<ChatWindow api={rpc.request} changes={changes}/>);

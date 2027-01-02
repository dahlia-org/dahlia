import { Electroview } from "electrobun/view";
import { viewRequestTimeoutMs } from "../contract/request";
import type { API } from "../contract/api";
import { gatewayDestination } from "../contract/setting-navigation";
import { requestSetting } from "../ui/setting-request";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import { focusClickedControls } from "../ui/control-focus";
import { recoverPendingEdit } from "../ui/recovery/edit-journal";
import { renderMermaid } from "../ui/summary/mermaid";
import { fileOperations } from "./file-operations";
import { renderCanvas } from "./canvas-image";

focusClickedControls();

const changes = new EventTarget();
const files=fileOperations(request=>rpc.request.startFileOperation(request));
const rpc = Electroview.defineRPC<API>({
  maxRequestTime: viewRequestTimeoutMs,
  handlers: { requests:{renderCanvas, renderMermaid:({source})=>renderMermaid(source), revealSetting:destination=>requestSetting(changes,destination), canReload: ({lock}) => {
    if (!document.querySelector('.shell') || !changes.dispatchEvent(new Event("canReload", {cancelable:true}))) return false;
    if (lock) document.body.inert = true;
    return true;
  }}, messages: {
    libraryDirty: ({token}) => changes.dispatchEvent(new Event("library:"+token)),
    fileResult:files.finish,
    updateChanged: ({status}) => {
      if (status !== "restarting") document.body.inert = false;
      changes.dispatchEvent(new Event("updateChanged"));
    },
    appearanceChanged, changed: detail => changes.dispatchEvent(new CustomEvent("changed", {detail})),
    openMeeting: detail => changes.dispatchEvent(new CustomEvent("openMeeting",{detail})),
    newChat: () => changes.dispatchEvent(new Event("newChat")),
    showMain: detail => changes.dispatchEvent(new CustomEvent("showMain",{detail})),
    agentChatPending: () => changes.dispatchEvent(new Event("agentChatPending")),
  } },
});
new Electroview({ rpc });
void loadAppearance(rpc.request);

const api=Object.assign(Object.create(rpc.request) as typeof rpc.request,files.requests,{
  openGatewaySettings:()=>requestSetting(changes,gatewayDestination),
});

async function openWorkspace() {
  const workspace = await rpc.request.workspaceId({});
  return recoverPendingEdit(api,workspace);
}

export const mainWindowProps={api,changes,open:openWorkspace};

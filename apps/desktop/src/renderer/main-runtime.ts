import { Electroview } from "electrobun/view";
import { viewRequestTimeoutMs } from "../contract/request";
import type { API, Client } from "../contract/api";
import { requestSetting } from "../ui/setting-request";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import { focusClickedControls } from "../ui/control-focus";
import { recoverPendingEdit } from "../ui/recovery/edit-journal";
import { renderMermaid } from "../ui/summary/mermaid";
import { fileOperations } from "./file-operations";
import { renderCanvas } from "./canvas-image";

focusClickedControls();

export const changes = new EventTarget();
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
export const client:Client=Object.assign(Object.create(rpc.request),files.requests);
void loadAppearance(rpc.request);

export async function openWorkspace() {
  const workspace = await rpc.request.workspaceId({});
  return recoverPendingEdit(client,workspace);
}

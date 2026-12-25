import { translate } from "../ui/language";
import { Electroview } from "electrobun/view";
import { createRoot } from "react-dom/client";
import type { API } from "../contract/api";
import { App } from "../ui/App";
import { requestSetting } from "../ui/setting-route";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import { focusClickedControls } from "../ui/control-focus";
import { meetingEditKey, readEdit, removeEdit } from "../ui/recovery/edit-journal";
import { StartupRecovery } from "../ui/recovery/StartupRecovery";
import { renderCanvas } from "./canvas-image";

focusClickedControls();

const root = createRoot(document.getElementById("root")!);
const changes = new EventTarget();
const rpc = Electroview.defineRPC<API>({
  maxRequestTime: 300_000,
  handlers: { requests:{renderCanvas, revealSetting:destination=>requestSetting(changes,destination), canReload: ({lock}) => {
    if (!document.querySelector('.shell') || !changes.dispatchEvent(new Event("canReload", {cancelable:true}))) return false;
    if (lock) document.body.inert = true;
    return true;
  }}, messages: {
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

async function open() {
  try {
    const workspace = await rpc.request.workspaceId({});
    const saved = readEdit(localStorage, meetingEditKey(workspace));
    if (saved) {
      try {
        if (!saved.page) throw new Error(translate("編集の形式を読み取れません。"));
        await rpc.request.recover({workspace, page:saved.page});
        removeEdit(localStorage, saved);
      } catch (error) {
        root.render(<StartupRecovery workspace={workspace} saved={saved} failure={String(error)} reopen={open}/>);
        return;
      }
    }
    root.render(<App api={rpc.request} changes={changes} workspace={workspace}/>);
  } catch (error) {
    root.render(<p role="alert">{translate("会議を読み込めませんでした。")}{String(error)}
      <button onClick={open}>{translate("再試行")}</button></p>);
  }
}
void open();

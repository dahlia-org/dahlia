import { Electroview } from "electrobun/view";
import { createRoot } from "react-dom/client";
import type { PanelAPI } from "../contract/api";
import { RecordingPanel } from "../ui/RecordingPanel";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import "../ui/style.css";

const changes=new EventTarget();
const rpc = Electroview.defineRPC<PanelAPI>({maxRequestTime:300_000,handlers:{messages:{
  appearanceChanged,recordingSetupChanged:()=>changes.dispatchEvent(new Event("recordingSetupChanged")),
}}});
new Electroview({rpc});
void loadAppearance(rpc.request);
createRoot(document.getElementById("root")!).render(<RecordingPanel api={rpc.request} changes={changes}/>);

import { Electroview } from "electrobun/view";
import { render } from "@solidjs/web";
import type { CanvasAPI } from "../contract/api";
import { CanvasWindow } from "../ui/canvas/CanvasWindow";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import { focusClickedControls } from "../ui/control-focus";
import "../ui/style.css";

focusClickedControls();

let refresh = () => {};
const rpc = Electroview.defineRPC<CanvasAPI>({handlers:{messages:{refresh:()=>refresh(), appearanceChanged}}});
new Electroview({rpc});
void loadAppearance(rpc.request);
render(() => <CanvasWindow api={rpc.request} listen={handler=>{refresh=handler;}}/>,document.getElementById("root")!);

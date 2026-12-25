import { translate } from "../ui/language";
import { Electroview } from "electrobun/view";
import { createRoot } from "react-dom/client";
import type { CanvasAPI } from "../contract/api";
import { CanvasWindow } from "../ui/canvas/CanvasWindow";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import { focusClickedControls } from "../ui/control-focus";
import "../ui/style.css";

focusClickedControls();

const root = createRoot(document.getElementById("root")!);
const rpc = Electroview.defineRPC<CanvasAPI>({handlers:{messages:{refresh, appearanceChanged}}});
new Electroview({rpc});
void loadAppearance(rpc.request);
let sequence = 0;
async function refresh() {
  const request = ++sequence;
  try {
    const board = await rpc.request.source({});
    if (request===sequence) root.render(<CanvasWindow api={rpc.request} board={board}/>);
  } catch (error) {
    if (request===sequence) root.render(<p role="alert">{String(error)}<button onClick={refresh}>{translate("再試行")}</button></p>);
  }
}
void refresh();

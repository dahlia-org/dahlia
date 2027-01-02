import { Electroview } from "electrobun/view";
import { render } from "@solidjs/web";
import type { AgentViewAPI } from "../contract/api";
import { AgentDocument } from "../ui/AgentDocument";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import { focusClickedControls } from "../ui/control-focus";
import "../ui/style.css";

focusClickedControls();

const root = document.getElementById("root")!;
const rpc = Electroview.defineRPC<AgentViewAPI>({handlers:{messages:{appearanceChanged}}});
new Electroview({rpc});
void loadAppearance(rpc.request);
rpc.request.entry({}).then(entry=>render(()=><AgentDocument {...entry} api={rpc.request} standalone/>,root))
  .catch(reason=>render(()=><p role="alert">{String(reason)}</p>,root));

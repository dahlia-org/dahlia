import { Electroview } from "electrobun/view";
import { createRoot } from "react-dom/client";
import type { AgentViewAPI } from "../contract/api";
import { AgentDocument } from "../ui/AgentDocument";
import { appearanceChanged, loadAppearance } from "../ui/appearance";
import "../ui/style.css";

const root=createRoot(document.getElementById("root")!);
const rpc=Electroview.defineRPC<AgentViewAPI>({handlers:{messages:{appearanceChanged}}});
new Electroview({rpc});
void loadAppearance(rpc.request);
rpc.request.entry({}).then(entry=>root.render(<AgentDocument {...entry} api={rpc.request} standalone/>))
  .catch(reason=>root.render(<p role="alert">{String(reason)}</p>));

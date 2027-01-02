import { render } from "@solidjs/web";
import { changes, client, openWorkspace } from "./main-runtime";
import { gatewayDestination } from "../contract/setting-navigation";
import { requestSetting } from "../ui/setting-request";
import { MainWindow } from "../ui/MainWindow";
import "../ui/style.css";

const api=Object.assign(Object.create(client) as typeof client,{
  openGatewaySettings:()=>requestSetting(changes,gatewayDestination),
});
render(()=><MainWindow watch={import.meta.env.MODE==="watch"} api={api} changes={changes} open={openWorkspace}/>,document.getElementById("root")!);

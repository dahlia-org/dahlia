import { render } from "@solidjs/web";
import { mainWindowProps } from "./main-runtime";
import { MainWindow } from "../ui/MainWindow";
import "../ui/style.css";

render(()=><MainWindow {...mainWindowProps} watch={import.meta.env.MODE==="watch"}/>,document.getElementById("root")!);

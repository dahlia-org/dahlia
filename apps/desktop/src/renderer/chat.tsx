import { render } from "@solidjs/web";
import { ChatWindow } from "../ui/chat/ChatWindow";
import { chatWindowProps } from "./chat-runtime";

render(()=><ChatWindow {...chatWindowProps}/>,document.getElementById("root")!);

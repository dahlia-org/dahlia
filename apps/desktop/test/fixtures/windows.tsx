import { render } from "@solidjs/web";
import { CanvasWindow } from "../../src/ui/canvas/CanvasWindow";
import { AgentDocument } from "../../src/ui/AgentDocument";
export { setLanguage } from "../../src/ui/language-core";
export { flush } from "solid-js";
export { subscribeLibraryPage } from "../../src/ui/search/library-page";

export function mount(props:Parameters<typeof CanvasWindow>[0]) {
  return render(()=><CanvasWindow {...props}/>,document.body);
}

export function mountAgent(props:Parameters<typeof AgentDocument>[0]) {
  return render(()=><AgentDocument {...props}/>,document.body);
}

import { createSignal } from "solid-js";
import { Tabs } from "../../lib/components/ui/tabs";
import { DropdownMenu } from "../../lib/components/ui/popover";
import { ChatMarkdown } from "../../lib/screens/ChatMarkdown";

export function mountControls() {
  const [value,select] = createSignal("a");
  const items = ["a","b","c"].map(value=>({value,label:value,disabled:value==="b",content:()=>value+" panel"}));
  return render(()=><>
    <Tabs label="tabs" value={value()} items={items} select={select}/>
    <DropdownMenu label="menu" trigger="choose" value={value()} items={items} select={select}/>
  </>,document.body);
}

export function mountMarkdown(props:Parameters<typeof ChatMarkdown>[0]) {
  return render(()=><ChatMarkdown {...props}/>,document.body);
}

import { ChatWindow } from "../../src/ui/chat/ChatWindow";

export function mountChat(props:Parameters<typeof ChatWindow>[0]) {
  return render(()=><ChatWindow {...props}/>,document.body);
}

import { MainWindow } from "../../src/ui/MainWindow";
import { recoverPendingEdit } from "../../src/ui/recovery/edit-journal";

export function mountMain(props:Omit<Parameters<typeof MainWindow>[0],"open"> & {recover:Parameters<typeof recoverPendingEdit>[0]["recover"]}) {
  return render(()=><MainWindow {...props} open={()=>recoverPendingEdit(props,"workspace")}/>,document.body);
}

import { AppearanceSettings } from "../../src/ui/settings/AppearanceSettings";
export function mountAppearanceSettings(props:Parameters<typeof AppearanceSettings>[0]) {
  return render(()=><AppearanceSettings {...props}/>,document.body);
}

import { RecordButton } from "../../src/ui/Recording";
export function mountRecordButton(props:Parameters<typeof RecordButton>[0]) {
  return render(()=><RecordButton {...props}/>,document.body);
}

import { ToolConfirmation } from "../../src/ui/ToolConfirmation";
export function mountToolConfirmation(props:Parameters<typeof ToolConfirmation>[0]) {
  return render(()=><ToolConfirmation {...props}/>,document.body);
}

import { RunStatus } from "../../src/ui/chat/WorkLog";
export function mountRunStatus(props:Parameters<typeof RunStatus>[0]) {
  return render(()=><RunStatus {...props}/>,document.body);
}

import { AutomationEditor } from "../../src/ui/agents/AutomationEditor";
export function mountAutomationEditor(props:Parameters<typeof AutomationEditor>[0]) {
  return render(()=><AutomationEditor {...props}/>,document.body);
}

import { TaskRow } from "../../src/ui/agents/TaskRow";
export function mountTaskRow(props:Parameters<typeof TaskRow>[0]) {
  return render(()=><TaskRow {...props}/>,document.body);
}

import { TaskEditor } from "../../src/ui/agents/TaskEditor";
export function mountTaskEditor(props:Parameters<typeof TaskEditor>[0]) {
  return render(()=><TaskEditor {...props}/>,document.body);
}

import { IntakeIcon } from "../../src/ui/agents/intake/IntakeIcon";
export function mountIntakeIcon(props:Parameters<typeof IntakeIcon>[0]) {
  return render(()=><IntakeIcon {...props}/>,document.body);
}

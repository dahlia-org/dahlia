import { Inbox, Mail } from "@lucide/solid";
import { intakeKind, isGmail } from "../../../contract/gateway";
import "./intake-icon.css";

export function SlackLogo() {
  return <span class="intake-logo" data-source="slack" aria-hidden="true"/>;
}

export function GmailLogo() {
  return <span class="intake-logo" data-source="gmail" aria-hidden="true"/>;
}

export function IntakeIcon(props:{service:string}) {
  const kind=()=>intakeKind(props.service);
  return <>{kind()==="slack" ? <SlackLogo/> : kind()==="mail" ?
    isGmail(props.service) ? <GmailLogo/> : <Mail aria-hidden="true"/> : <Inbox aria-hidden="true"/>}</>;
}

import { Inbox, Mail } from "lucide-react";
import { intakeKind, isGmail } from "../../../contract/gateway";
import "./intake-icon.css";

export function SlackLogo() {
  return <span className="intake-logo" data-source="slack" aria-hidden="true"/>;
}

export function GmailLogo() {
  return <span className="intake-logo" data-source="gmail" aria-hidden="true"/>;
}

export function IntakeIcon({service}:{service:string}) {
  const kind=intakeKind(service);
  if (kind==="slack") return <SlackLogo/>;
  if (kind==="mail") return isGmail(service) ? <GmailLogo/> : <Mail aria-hidden/>;
  return <Inbox aria-hidden/>;
}

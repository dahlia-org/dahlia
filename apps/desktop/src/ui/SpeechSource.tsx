import { Mic, Monitor } from "lucide-react";
import type { AudioInput } from "../contract/media";
import { translate } from "./language";

export function SpeechSource({source}: {source:AudioInput}) {
  const Icon = source === "mic" ? Mic : Monitor;
  return <Icon className="speech-source" role="img" aria-label={source === "mic" ? translate("マイク") : "Mac"}/>;
}

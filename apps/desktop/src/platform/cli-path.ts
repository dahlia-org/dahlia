import { homedir } from "node:os";

export function cliPath() {
  return [process.env.PATH,homedir()+"/.local/bin","/opt/homebrew/bin","/usr/local/bin"].filter(Boolean).join(":");
}

import { homedir } from "node:os";
import { join } from "node:path";
import { runCli } from "../platform/dahlia";
import { Databricks, toolCredentials } from "../platform/databricks";
import { withTokenLock } from "../storage/connections";
import { dataFolder } from "../storage/directory";

const args=process.argv.slice(2);
const profile=args[0]==="--dev-profile" ? args.splice(0,2)[1] : undefined;
const root=join(homedir(),dataFolder(profile));
await runCli(new Databricks(root,withTokenLock,args[0]==="mcp" ? toolCredentials(root) : undefined,undefined,
  join(import.meta.dir,"databricks-client.json")),args);

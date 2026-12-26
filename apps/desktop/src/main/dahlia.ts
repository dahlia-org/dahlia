import { homedir } from "node:os";
import { join } from "node:path";
import { runCli } from "../platform/dahlia";
import { Databricks } from "../platform/databricks";
import { withTokenLock } from "../storage/connections";
import { dataFolder } from "../storage/directory";

const args=process.argv.slice(2);
const profile=args[0]==="--dev-profile" ? args.splice(0,2)[1] : undefined;
await runCli(new Databricks(join(homedir(),dataFolder(profile)),withTokenLock,undefined,undefined,
  join(import.meta.dir,"databricks-client.json")),args);

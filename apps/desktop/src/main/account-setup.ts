import type { AccountRequests } from "../contract/connections";
import type { Handlers } from "../contract/request";
import { externalPi } from "../platform/external-pi";
import { mcpPath } from "../platform/mcp-client";
import type { piLaunch } from "./pi-launch";

type Options={
  launch:ReturnType<typeof piLaunch>;
  pi:{managedInstalled():Promise<boolean>;install(signal:AbortSignal):Promise<void>};
  changed:()=>void;
};

export function accountSetup(options:Options):Handlers<AccountRequests> {
  const {launch,pi}=options;
  let active:AbortController|undefined;
  return {
    cancelAccount(){active?.abort();},
    async prepareAccount() {
      if (active) throw new Error("別の接続操作が進行中です。");
      active=new AbortController();
      const {signal}=active;
      try {
        const config=launch.read();
        if (!config.managed) {
          const path=Bun.which("pi",{PATH:await mcpPath()});
          for (const binary of new Set([config.binary,config.resolvedBinary,path])) {
            if (!binary) continue;
            const found=await externalPi(binary).catch(()=>undefined);
            if (!found || !Bun.semver.satisfies(found.version,">=1.10.0 <2")) continue;
            signal.throwIfAborted();
            launch.resolveBinary(binary,config.revision);
            if (launch.read().revision!==config.revision) options.changed();
            return;
          }
        }
        const installed=await pi.managedInstalled();
        signal.throwIfAborted();
        if (!installed) await pi.install(signal);
        signal.throwIfAborted();
        if (!config.managed) await launch.handlers.changePiLaunch({revision:config.revision,change:{action:"managed",managed:true}});
        if (!installed || !config.managed) options.changed();
      } finally { active=undefined; }
    },
  };
}

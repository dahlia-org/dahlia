import { basename } from "node:path";
import type { SummaryExportRequests, SummaryTarget } from "../contract/library";
import type { Handlers } from "../contract/request";
import { exportDirectory } from "../platform/export";
import { matchesSummaryFile, writeSummaryFile } from "../platform/summary-file";
import type { Store } from "../storage/store";

export type SummaryFileServices = {
  store: Pick<Store,"summaryExports">;
  chooseDirectory: () => Promise<string[]>;
  showItemInFolder: (path:string) => void;
  openInObsidian: (path:string) => Promise<boolean>;
};

export function summaryExportRequests(services:SummaryFileServices):Handlers<SummaryExportRequests> {
  const files=services.store.summaryExports;

  function requireDestination(target:SummaryTarget & {token:string}) {
    const file=files.destination(target);
    if (!file || file.token!==target.token) throw new Error("保存先が変わりました。要約を開き直してください。");
    return file;
  }

  return {
    summaryFile: target=>{
      const file=files.destination(target);
      return file ? {name:basename(file.path),token:file.token} : null;
    },
    saveSummaryFile: async target=>{
      const directory=exportDirectory(await services.chooseDirectory());
      if (!directory) return null;
      const {version,title,body}=files.resolve(target);
      const {path,identity}=await writeSummaryFile(directory,title,body);
      return {name:basename(path),token:files.remember(version,path,identity)};
    },
    openSummaryFile: async target=>{
      const file=requireDestination(target);
      if (!await matchesSummaryFile(file)) throw new Error("元のファイルが見つかりません。もう一度書き出してください。");
      requireDestination(target);
      if (target.app==="finder") return services.showItemInFolder(file.path);
      if (target.app!=="obsidian" || !await services.openInObsidian(file.path).catch(()=>false)) {
        throw new Error("Obsidian で開けません。Finder でファイルを確認してください。");
      }
    },
    forgetSummaryFile: target=>files.forget(target,target.token),
  };
}

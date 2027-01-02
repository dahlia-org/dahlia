import type { DictionaryStatus, DictionaryTask } from "../../contract/search-dictionary";
import { translate } from "../language-core";

export const compatible = (version: string) => version.startsWith("6.");
export const included = () => translate("内蔵 IPADIC");
export const megabytes = (size: number) => `${Math.ceil(size / 1_000_000)} MB`;

export function activeName(status: DictionaryStatus) {
  const {system, user} = status.active;
  const version = status.releases.find(release => release.id === system)?.version;
  const name = !system ? included() : version ? `NEologd ${version}` : translate("辞書が見つかりません");
  return user ? translate("{0} ＋ ユーザー辞書", name) : name;
}

function taskMessage(task: DictionaryTask, remaining: number) {
  switch (task.state) {
    case "cancelled": return translate("変更を中止しました。");
    case "changed": return translate("辞書が変更されました。内容を確認してもう一度お試しください。");
    case "invalid": return translate("ユーザー辞書の形式を確認してください。");
    case "failed": return translate("辞書を変更できませんでした。ファイルと接続を確認してください。検索には元の辞書を使います。");
    case "done": return task.operation === "rebuild" ? translate("全文検索を再構築しました。") : null;
    case "running":
      if (task.operation === "rebuild") return remaining ? translate("再構築中 · 残り {0} 件", remaining) : translate("辞書を準備しています…");
      if (task.total && task.received !== task.total) return translate("辞書を取得中 · {0} / {1}", megabytes(task.received ?? 0), megabytes(task.total));
      return translate("辞書を確認しています…");
  }
}

export function indexStatus(status:DictionaryStatus,choosing:boolean) {
  const {active, selected, progress: {task, remaining, failed}} = status;
  const pending = active.system !== selected.system || active.user !== selected.user;
  const unsupported = (id: string | null) => id && !status.releases.some(item => item.id === id && item.installed && compatible(item.version));
  const warning = status.invalid ? translate("ユーザー辞書の形式を確認してください。")
    : unsupported(selected.system) ? translate("内蔵 IPADIC または対応する辞書を選択してください。")
    : status.progress.unavailable ? translate("使用中の辞書を読み込めません。辞書を選び直して再構築してください。")
    : failed ? translate("索引を作成できなかった項目が {0} 件あります。", failed) : null;
  const message = task && !(task.state === "done" && (pending || choosing || warning)) ? taskMessage(task, remaining) : null;
  const running = task?.state === "running";
  const error = warning || task && ["failed", "changed", "invalid"].includes(task.state);
  return {task,remaining,pending,warning,message,running,error,invalid:status.invalid || !!unsupported(selected.system)};
}

import { useMemo } from "react";
import type { FileReview } from "../../contract/chat-files";
import { translate } from "../language";
import { fileChanges, visibleLines } from "./file-changes";

const titles = {list: "ファイルの一覧を共有", read: "文書の内容を共有", create: "文書を新規作成", replace: "文書の上書きを確認"} as const;

export function fileReviewTitle(request: FileReview) {
  return translate(titles[request.action]);
}

function Preview({body}: {body: string}) {
  return body ? <pre dir="auto">{body}</pre> : <small>{translate("空の文書")}</small>;
}

function ChangedLines({lines, start, added}: {lines: string[]; start: number; added?: boolean}) {
  if (!lines.length) return null;
  const range = lines.length === 1 ? translate("{0} 行目", start) : translate("{0}〜{1} 行目", start, start + lines.length - 1);
  return <div className={added ? "file-added" : "file-removed"}>
    <strong><span aria-hidden="true">{added ? "+" : "−"}</span>{translate(added ? "変更後" : "変更前")} · {range}</strong>
    <pre dir="auto">{visibleLines(lines)}</pre>
    {!/[\r\n]$/.test(lines.at(-1)!) && <small>{translate("末尾に改行なし")}</small>}
  </div>;
}

function Replacement({before, body}: {before: string; body: string}) {
  const changes = useMemo(() => fileChanges(before, body), [before, body]);
  return <>
    <small>{translate("変更範囲は {0} か所です。この Mac の文書を上書きします。", changes.length)}</small>
    {changes.map((change, index) => {
      const previous = changes[index - 1];
      const gap = previous && change.oldLine - previous.oldLine - previous.removed.length;
      return <div className="file-change" key={`${change.oldLine}:${change.newLine}`}>
        {gap > 0 && <small className="file-gap">{translate("変更のない {0} 行", gap)}</small>}
        <ChangedLines lines={change.removed} start={change.oldLine}/>
        <ChangedLines lines={change.added} start={change.newLine} added/>
      </div>;
    })}
    <details><summary>{translate("保存する全文を確認")}</summary><Preview body={body}/></details>
    <details><summary>{translate("元の全文を確認")}</summary><Preview body={before}/></details>
  </>;
}

export function FileDetails({request}: {request: FileReview}) {
  return <div className="file-review">
    <bdi dir="ltr">{request.path}</bdi>
    {request.action === "list" ? <>
      <small>{translate("この一覧を会話の AI に送信します。ファイルの中身は含みません。")}</small>
      {request.entries.length ? <pre>{request.entries.join("\n")}</pre> : <small>{translate("対象の文書やフォルダはありません。")}</small>}
      {request.more && <small>{translate("一覧の一部のみを表示・送信します。")}</small>}
    </> : request.action === "replace" ? <Replacement before={request.before} body={request.body}/> : <>
      <small>{request.action === "read" ? translate("この全文を会話の AI に送信します。") : translate("この内容で Mac に新しい文書を保存します。")}</small>
      <Preview body={request.body}/>
    </>}
  </div>;
}

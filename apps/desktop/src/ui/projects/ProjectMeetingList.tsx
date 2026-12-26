import { ChevronLeft, ChevronRight, FileText, NotebookPen } from "lucide-react";
import type { Client } from "../../contract/api";
import { projectPageSize } from "../../contract/library";
import { translate } from "../language";
import { clock, date } from "../time";
import { ProjectQuery } from "./ProjectQuery";

type Props = {
  api: Pick<Client, "projectMeetings">;
  revision: number;
  id: string;
  day?: number;
  current?: string;
  menu?: boolean;
  offset: number;
  page: (offset: number) => void;
  select: (id: string) => void;
};

export function ProjectMeetingList({api, id, current, menu, day, revision, offset, page, select}: Props) {
  return <ProjectQuery key={`${id}:${day}:${offset}`} revision={revision}
    load={() => api.projectMeetings({id, day, offset})}>{({items, more}) => <>
    {(offset > 0 || more) && <div className="project-pager">
      <span role="status">{items.length ? translate("{0}〜{1} 件目", offset + 1, offset + items.length) : translate("このページに会議はありません。")}</span>
      <button className="quiet" disabled={!offset} aria-label={translate("前のページ")} onClick={() => page(offset - projectPageSize)}><ChevronLeft/></button>
      <button className="quiet" disabled={!more} aria-label={translate("次のページ")} onClick={() => page(offset + projectPageSize)}><ChevronRight/></button>
    </div>}
    {!menu && !offset && !items.length && (day !== undefined ? <p className="notice" role="status">{translate("この日の会議はありません。")}</p> :
      <div className="empty"><NotebookPen/><b>{translate("まだ会議はありません。")}</b>
        {translate("サイドバーで会議を選び、「整理…」からここに移動できます。")}</div>)}
    <div className="project-meetings">
      {items.map(item => <button key={item.id} className="row" aria-current={current ? current===item.id : undefined} aria-description={item.title} onClick={() => select(item.id)}>
        {menu && <FileText/>}
        <bdi className="truncate">{item.title}</bdi>
        {!menu && <><time dateTime={new Date(item.date).toISOString()}>{day === undefined ? date(item.date) : clock(item.date)}</time>
        <ChevronRight/></>}
      </button>)}
    </div>
  </>}</ProjectQuery>;
}

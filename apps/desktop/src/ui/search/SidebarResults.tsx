import { ChevronRight, Image, ScanText } from "lucide-react";
import type { ImageHit, Project, ProjectHit } from "../../contract/library";
import { ProjectMark } from "../projects/ProjectMark";
import { Highlight } from "../Highlight";
import { language, projectLabel, translate } from "../language";
import { date, elapsed } from "../time";
import { pageFor, type Scope } from "./sidebar-scopes";
import type { useSidebarSearch } from "./useSidebarSearch";

type Search = ReturnType<typeof useSidebarSearch>;
const labels = {meetings: "会議", chats: "チャット", images: "画像", projects: "プロジェクト"} as const;

function count(scope: Scope, {filter, result, chats, error}: Search) {
  if (scope === "chats") return chats.error ? "!" : chats.pending ? "…" : `${chats.items.length}${chats.more ? "+" : ""}`;
  const {offset, page} = pageFor(scope, filter, result)!;
  return error ? "!" : page ? `${offset + page.items.length}${page.more ? "+" : ""}` : "…";
}

export function SearchScopes({search, focus}: {search: Search; focus: () => void}) {
  const {scopes, scope, choose} = search;
  if (scopes.length < 2) return null;
  return <div className="search-scopes" role="group" aria-label={translate("検索対象")} onKeyDown={event => {
    if (event.key === "Escape") { event.preventDefault(); focus(); return; }
    if (event.key !== "ArrowRight" && event.key !== "ArrowLeft") return;
    event.preventDefault();
    const buttons = [...event.currentTarget.querySelectorAll("button")];
    const current = buttons.findIndex(button => button.contains(event.target as Node));
    if (current < 0) return;
    const index = (current + (event.key === "ArrowRight" ? 1 : -1) + scopes.length) % scopes.length;
    choose(scopes[index]!);
    buttons[index]?.focus();
  }}>
    {scopes.map(key => <button type="button" key={key} data-scope={key} aria-pressed={scope === key}
      aria-controls="search-results" onClick={() => choose(key)}>
      <bdi>{translate(labels[key])}</bdi><span>{count(key, search)}</span>
    </button>)}
  </div>;
}

export function ProjectResults({items, projects, selected, open}: {items: ProjectHit[]; projects?: Project[]; selected?: string; open: (id: string) => void}) {
  if (!items.length) return <p className="notice" role="status">{translate("一致するプロジェクトはありません。")}</p>;
  return <div className="project-results">
    {items.map(({id, name, matchText}) => <button type="button" className="row" key={id} aria-current={selected === id}
      aria-description={projectLabel(name)} onClick={() => open(id)}><ProjectMark appearance={projects?.find(project => project.id === id)?.appearance}/>
      <bdi className="truncate"><Highlight text={projectLabel(name)} match={matchText}/></bdi>
      <ChevronRight aria-hidden/></button>)}
  </div>;
}

export function ImageResults({items, selected, open}: {items: ImageHit[]; selected?: string; open: (hit: ImageHit) => void}) {
  const when = new Intl.DateTimeFormat(language(), {month: "numeric", day: "numeric", hour: "2-digit", minute: "2-digit"});
  if (!items.length) return <p className="notice" role="status">{translate("画像の説明や認識した文字に一致がありません。")}</p>;
  return <div className="image-results">
    {items.map(hit => {
      const {title, shot, captured, offsetMs, source, excerpt, matchText} = hit;
      const Icon = source === "ocr" ? ScanText : Image;
      return <button type="button" className="row" key={shot} aria-current={shot === selected} onClick={() => open(hit)}
        aria-description={`${title} · ${date(captured)}\n${excerpt}`}>
        <span className="image-origin"><Icon aria-hidden/>{translate(source === "ocr" ? "認識した文字" : "画像の説明")}
          <time>{offsetMs == null ? when.format(captured) : elapsed(offsetMs)}</time></span>
        <span className="image-excerpt"><Highlight text={excerpt} match={matchText}/></span>
        <bdi className="truncate">{title}</bdi>
      </button>;
    })}
  </div>;
}

export function SearchPaging({paging, move}: Pick<Search, "paging" | "move">) {
  if (!paging || !paging.offset && !paging.page?.more) return null;
  return <div className="paging">
    <button disabled={!paging.offset} onClick={() => move(-1)}>{translate("前へ")}</button>
    {paging.page?.items.length ? <span>{paging.offset + 1}–{paging.offset + paging.page.items.length}</span> : null}
    <button disabled={!paging.page?.more} onClick={() => move(1)}>{translate("次へ")}</button>
  </div>;
}

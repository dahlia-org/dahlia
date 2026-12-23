import { Activity, Archive, AudioLines, Brain, CalendarDays, Cable, Compass, HardDrive, KeyRound, Link2, Palette, Plug, Search, Sparkles, UserRound, WandSparkles, Settings2, Boxes, SlidersHorizontal, ChartNoAxesCombined, Workflow } from "lucide-react";
import type { KeyboardEvent, RefObject } from "react";
import { language, translate } from "../language";
import { settingPages } from "../../contract/setting-navigation";
import { detailPages, parentPage, settingsGroups, type Category, type categories } from "./categories";

const icons = {
  recording: AudioLines, appearance: Palette, calendar: CalendarDays, general: Settings2,
  permissions: KeyRound, providers: Cable, models: Sparkles, profile: UserRound, memory: Brain,
  skills: WandSparkles, mcp: Plug, storage: HardDrive, backup: Archive, search: Search, meetingLinks: Link2, diagnostics: Activity,
  workspace:Boxes, runtime:SlidersHorizontal, tracing:ChartNoAxesCombined, connectors:Workflow,
};

export function SettingsDetails({active,select}:Pick<Props,"active"|"select">) {
  if (!active) return null;
  const root=parentPage(active);
  const details=detailPages[root];
  if (!details) return null;
  return <div className="settings-details" role="group" aria-label={settingPages[root][language()]}>
    {details.map(id=><button type="button" key={id} data-page={id} aria-pressed={active===id} onClick={()=>select(id)}>
      {id==="recording" ? translate("文字起こし") : id==="runtime" ? translate("一般") : settingPages[id][language()]}
    </button>)}
  </div>;
}

type Props = {
  navigation: RefObject<HTMLElement | null>;
  search: RefObject<HTMLInputElement | null>;
  matches: typeof categories;
  active?: Category;
  select: (category: Category) => void;
  guideTitle?: string;
  guide?: () => void;
  guideHint?: string;
};

export function SettingsNavigation({navigation, search, matches, active, select, guideTitle, guide, guideHint}: Props) {
  function move(event: KeyboardEvent<HTMLElement>) {
    if (event.nativeEvent.isComposing || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
    const rows = [...event.currentTarget.querySelectorAll<HTMLButtonElement>("button:enabled")];
    const index = rows.indexOf(event.target as HTMLButtonElement);
    if (index < 0) return;
    const horizontal = event.currentTarget.scrollWidth > event.currentTarget.clientWidth;
    let target: HTMLElement | undefined | null;
    if (event.key === "Home") target = rows[0];
    else if (event.key === "End") target = rows.at(-1);
    else if (event.key === "ArrowUp" || horizontal && event.key === "ArrowLeft") target = index ? rows[index - 1] : search.current;
    else if (event.key === "ArrowDown" || horizontal && event.key === "ArrowRight") target = rows[index + 1];
    else return;
    event.preventDefault();
    target?.focus();
  }

  return <nav ref={navigation} aria-label={translate("設定のカテゴリ")} onKeyDown={move}>
    {settingsGroups.map(group=>{
      const rows=group.pages.map(id=>{
        const match=matches.find(item=>parentPage(item.id)===id);
        if (!match) return null;
        const Icon=icons[id];
        return <button type="button" key={id} data-page={id} aria-current={active && parentPage(active)===id ? "page" : undefined}
          onClick={()=>select(match.id)}><Icon aria-hidden/>{settingPages[id][language()]}</button>;
      });
      if (!rows.some(Boolean)) return null;
      return <div className="settings-group" key={group.title}><h3>{translate(group.title)}</h3>{rows}</div>;
    })}
    {guideTitle && <button type="button" className="guide-link" disabled={!guide} onClick={guide}
      aria-description={guideHint} aria-current={!active ? "page" : undefined}>
      <Compass/>{guideTitle}
    </button>}
  </nav>;
}

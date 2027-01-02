import { Show } from "solid-js";
import { createTranslator } from "../language";
import { Award, BookOpen, BriefcaseBusiness, Building2, ChartNoAxesCombined, Clapperboard, CodeXml,
  Dumbbell, Earth, FlaskConical, Folder, Globe, GraduationCap, HeartPulse, Lightbulb, Music, NotebookText,
  Paintbrush, Palette, PawPrint, PenLine, Plane, Scale, Sparkles, Sprout, Stethoscope, Tag, Terminal, Wallet,
  Wrench, Check } from "@lucide/solid";
import { defaultProjectAppearance, type ProjectAppearance, type ProjectIcon, projectColors, projectIcons, type ProjectColor } from "../../contract/project-appearance";
import type { Message } from "../language-core";

export const symbols = {
  folder: [Folder, "フォルダ"], work: [BriefcaseBusiness, "仕事"], workspace: [Building2, "オフィス"],
  analytics: [ChartNoAxesCombined, "分析"], finance: [Wallet, "財務"], balance: [Scale, "天秤"],
  award: [Award, "受賞"], tag: [Tag, "タグ"], notes: [NotebookText, "メモ"], writing: [PenLine, "執筆"],
  book: [BookOpen, "読書"], education: [GraduationCap, "教育"], code: [CodeXml, "コード"],
  terminal: [Terminal, "ターミナル"], tools: [Wrench, "工具"], ideas: [Lightbulb, "アイデア"],
  science: [FlaskConical, "科学"], medical: [Stethoscope, "医療"], fitness: [Dumbbell, "運動"],
  wellness: [HeartPulse, "健康"], music: [Music, "音楽"], entertainment: [Clapperboard, "映画"],
  art: [Palette, "アート"], painting: [Paintbrush, "絵画"], spark: [Sparkles, "きらめき"], travel: [Plane, "旅行"],
  global: [Earth, "地球"], globalWorkspace: [Globe, "世界"], animals: [PawPrint, "動物"], plant: [Sprout, "植物"],
} satisfies Record<ProjectIcon, [typeof Folder, Message]>;

const colors = {
  neutral: "グレー", red: "赤", orange: "オレンジ", yellow: "黄", green: "緑", blue: "青", purple: "紫", pink: "ピンク",
} satisfies Record<ProjectColor, Message>;

export function ProjectMark(props:{appearance?:ProjectAppearance}) {
  const value=()=>props.appearance ?? defaultProjectAppearance;
  return <span class="project-mark" data-color={value().color} data-symbol={value().icon} aria-hidden="true">
    <Show when={symbols[value().icon][0]} keyed>{Icon=><Icon/>}</Show>
  </span>;
}

export function AppearancePicker(props:{value:ProjectAppearance;change:(value:ProjectAppearance)=>void}) {
  const t=createTranslator();
  return <div class="project-picker" data-color={props.value.color}>
    <div class="project-picker-label">{t("アイコンと色")}
      <button class="quiet" type="button" disabled={props.value.icon===defaultProjectAppearance.icon && props.value.color===defaultProjectAppearance.color}
        onClick={()=>props.change(defaultProjectAppearance)}>{t("既定に戻す")}</button>
    </div>
    <div class="project-swatches" role="radiogroup" aria-label={t("プロジェクトの色")}>
      {projectColors.map(color=><label data-color={color} aria-description={t(colors[color])}>
        <input type="radio" name="color" aria-label={t(colors[color])} value={color} checked={color===props.value.color}
          onChange={()=>props.change({...props.value,color})}/>
        <span><Show when={color===props.value.color}><Check/></Show></span>
      </label>)}
    </div>
    <div class="project-symbols" role="radiogroup" aria-label={t("プロジェクトのアイコン")}>
      {projectIcons.map(icon=>{
        const [Icon,label]=symbols[icon];
        return <label aria-description={t(label)}>
          <input type="radio" name="icon" aria-label={t(label)} value={icon} checked={icon===props.value.icon}
            onChange={()=>props.change({...props.value,icon})}/>
          <Icon/>
        </label>;
      })}
    </div>
  </div>;
}

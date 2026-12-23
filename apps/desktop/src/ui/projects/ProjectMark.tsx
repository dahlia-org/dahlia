import { Award, BookOpen, BriefcaseBusiness, Building2, ChartNoAxesCombined, Clapperboard, CodeXml,
  Dumbbell, Earth, FlaskConical, Folder, Globe, GraduationCap, HeartPulse, Lightbulb, Music, NotebookText,
  Paintbrush, Palette, PawPrint, PenLine, Plane, Scale, Sparkles, Sprout, Stethoscope, Tag, Terminal, Wallet,
  Wrench, type LucideIcon } from "lucide-react";
import { defaultProjectAppearance, type ProjectAppearance, type ProjectIcon } from "../../contract/project-appearance";
import type { Message } from "../language";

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
} satisfies Record<ProjectIcon, [LucideIcon, Message]>;

export function ProjectMark({appearance = defaultProjectAppearance}: {appearance?: ProjectAppearance}) {
  const [Icon] = symbols[appearance.icon];
  return <span className="project-mark" data-color={appearance.color} data-symbol={appearance.icon} aria-hidden><Icon/></span>;
}

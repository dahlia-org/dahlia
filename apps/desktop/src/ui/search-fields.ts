import type { SearchField } from "../contract/search";
import type { Message } from "./language-core";

export const searchFields = {
  title: {label: "タイトル", tab: "text"}, event: {label: "予定", tab: "info"},
  labels: {label: "説明とタグ", tab: "info"},
  participants: {label: "参加者", tab: "info"}, summary: {label: "要約", tab: "summary"},
  note: {label: "メモ", tab: "note"}, canvas: {label: "Canvas", tab: "canvas"},
  transcript: {label: "発話", tab: "text"}, image: {label: "画像", tab: "images"},
} as const satisfies Record<SearchField, {label: Message; tab: string}>;

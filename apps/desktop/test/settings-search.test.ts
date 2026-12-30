import { processingStages, workspaceStep, workspaceSteps } from "../src/ui/settings/meeting-processing";
import {expect, test} from "bun:test";
import {settingPages} from "../src/contract/setting-navigation";
import {categories, detailPages, matchesSetupGuide, matchingCategories, parentPage, restoredCategory, settingsGroups} from "../src/ui/settings/categories";

test("settings navigation covers each page once and opens the parent before its details", () => {
  expect(settingsGroups.map(group=>[group.title,"hidden" in group])).toEqual([
    ["アプリ",true],["ミーティング",false],["Bots",false],["データと接続",false],["サポート",true],
  ]);
  expect(settingsGroups.find(group=>group.title==="Bots")?.pages[0]).toBe("providers");
  const roots = settingsGroups.flatMap(group => group.pages);
  expect(roots).toHaveLength(19);
  expect(roots).not.toContain("memory");
  expect(restoredCategory("memory")).toBe("general");
  expect(matchingCategories("MCP インポート").map(item=>item.id)).toEqual(["connections"]);
  for (const term of ["自動取り込み","取り込みのモデル","Automatic intake","Intake model"]) {
    expect(matchingCategories(term).map(item=>item.id)).toContain("chat");
  }
  expect(roots).not.toContain("models");
  expect(matchingCategories("モデルの表示設定").map(item=>item.id)).toEqual(["providers"]);
  expect(Object.keys(settingPages).sort()).toEqual(roots.flatMap(root => detailPages[root] ?? [root]).sort());
  for (const root of roots) expect(categories.find(item => parentPage(item.id) === root)?.id).toBe(root);
  expect(parentPage(matchingCategories("OCR")[0]!.id)).toBe("recording");
  expect(parentPage(matchingCategories("chat file access")[0]!.id)).toBe("chat");
  for (const term of ["手動タスク","Manual task","チャットのファイル","Chat files"]) expect(matchingCategories(term)[0]?.id).toBe("chat");
  expect(parentPage("workspace")).toBe("recording");
  expect(parentPage("plugins")).toBe("plugins");
});

test("a remembered category reopens its current home after pages move or disappear", () => {
  expect(restoredCategory(null)).toBe("general");
  expect(restoredCategory("unknown")).toBe("general");
  expect(restoredCategory("tracing")).toBe("diagnostics");
  expect(restoredCategory("files")).toBe("chat");
  expect(restoredCategory("models")).toBe("providers");
  expect(restoredCategory("workspace")).toBe("recording");
  expect(restoredCategory("subtitles")).toBe("recording");
  expect(restoredCategory("runtime")).toBe("runtime");
  expect(restoredCategory("plugins")).toBe("plugins");
});

test("guide search accepts the displayed labels and reordered localized keywords", () => {
  for (const query of ["", "初期設定を再開", "ガイド　初期", "Resume setup", "ＧＵＩＤＥ setup", "Onboarding"]) {
    expect(matchesSetupGuide(query)).toBe(true);
  }
  expect(matchesSetupGuide("AI 接続")).toBe(false);
  expect(matchesSetupGuide("guide abc")).toBe(false);
});

test("settings search matches all words, localized aliases and width variants", () => {
  const ids = (query: string) => matchingCategories(query).map(item => item.id);
  expect(matchingCategories("  ")).toEqual([...categories]);
  expect(new Set(ids("")).size).toBe(categories.length);
  expect(ids("詳細設定")).toEqual(["providers"]);
  expect(ids("作業フォルダ")).toEqual(["chat"]);
  expect(ids("処理場所")).toEqual(["recording"]);
  for (const query of ["managed Pi","Pi アンインストール","Pi binary path"]) expect(ids(query)).toEqual([]);
  expect(ids("Databricks アカウントを追加")).toEqual(["providers"]);
  expect(ids("Provider accounts")).toEqual(["providers"]);
  for (const query of ["プラグイン", "npm Git", "Pi prompts", "plugin packages"]) expect(ids(query)).toEqual(["plugins"]);
  for (const query of ["npm レジストリ", "Pi registry"]) expect(ids(query)).toEqual(["runtime"]);
  for (const query of ["Pi 環境変数","environment variables"]) expect(ids(query)).toEqual(["providers","runtime"]);
  for (const query of ["Claude Subscription","ChatGPT Subscription"]) expect(ids(query)).toEqual(["providers"]);
  expect(ids("Codex binary path")).toEqual([]);
  expect(ids("会議検知")).toEqual(["general","calendar"]);
  expect(ids("microphone notifications")).toEqual(["general","calendar"]);
  expect(ids("chat file access")).toEqual(["chat"]);
  for (const query of ["OpenJev", "AI 審査モデル", "カスタム指示", "Queue Steer"]) expect(ids(query)).toEqual(["chat"]);
  expect(ids("トレーシング")).toEqual([]);
  expect(ids("音声の使用状況")).toEqual(["diagnostics"]);
  expect(ids("app log")).toContain("diagnostics");
  expect(ids("settings ＡＤＶＡＮＣＥＤ")).toEqual(["providers"]);
  expect(ids("カレンダーソース")).toEqual(["calendar"]);
  expect(ids("calendar sources")).toEqual(["calendar"]);
  expect(ids("通知 ポップアップ")).toEqual(["general","calendar"]);
  expect(ids("interactive pop-up")).toEqual(["general","calendar"]);
  expect(ids("予定表 選択")).toEqual(["calendar"]);
  expect(ids("select calendars")).toEqual(["calendar"]);
  expect(ids("Zoom ブラウザ")).toEqual(["meetingLinks"]);
  expect(ids("meeting links Teams")).toEqual(["meetingLinks"]);
  expect(ids("音声　保存期間")).toEqual(["general"]);
  expect(ids("内蔵マイク 音量")).toEqual(["recording"]);
  expect(ids("microphone volume")).toEqual(["recording"]);
  expect(ids("マイクテスト")).toEqual(["permissions","recording"]);
  expect(ids("audio diagnostics")).toEqual(["permissions","recording","diagnostics"]);
  expect(ids("録音 翻訳")).toEqual(["subtitles"]);
  expect(ids("ダークモード　文字サイズ")).toEqual(["appearance"]);
  expect(ids("カラーテーマ")).toEqual(["appearance"]);
  expect(ids("color theme ocean")).toEqual(["appearance"]);
  expect(ids("表示言語")).toEqual(["general"]);
  expect(ids("検索 重み")).toEqual(["search"]);
  expect(ids("search ranking")).toEqual(["search"]);
  expect(ids("検索例 評価")).toEqual(["search"]);
  expect(ids("ranking ＮＤＣＧ")).toEqual(["search"]);
  expect(ids("ユーザー辞書 CSV")).toEqual(["search"]);
  expect(ids("neologd rebuild")).toEqual(["search"]);
  expect(ids("display language")).toEqual(["general"]);
  expect(ids("AI connections")).toEqual(["providers"]);
  expect(ids("MCP 接続を管理")).toEqual(["connectors"]);
  expect(ids("manage connections")).toEqual(["connectors"]);
  expect(ids("MCP 配信スキル")).toEqual(["mcp"]);
  expect(ids("MCP skills")).toEqual(["mcp"]);
  expect(ids("メニューバー 予定名")).toEqual(["appearance"]);
  expect(ids("講演 要約スタイル")).toEqual(["generation"]);
  expect(ids("時系列")).toEqual(["generation"]);
  expect(ids("詳細度")).toEqual(["generation"]);
  expect(ids("Google Drive")).toEqual(["generation", "calendar", "backup", "storage"]);
  expect(ids("gcloud ADC")).toEqual(["generation"]);
  expect(ids("カタログ スキーマ")).toEqual(["storage"]);
  expect(ids("Unity Catalog volume")).toEqual(["storage"]);
  expect(ids("Databricks restore")).toEqual(["backup"]);
  expect(ids("バックアップ 書き出し")).toEqual(["backup"]);
  expect(ids("import tar.gz")).toEqual(["backup"]);
  expect(ids("字幕 バックアップ")).toEqual([]);
});

test("every processing diagram label finds its settings in both languages",()=>{
  for (const {page,label} of [...processingStages,workspaceStep,...workspaceSteps]) {
    for (const query of Object.values(label)) expect(matchingCategories(query).map(item=>item.id)).toContain(page);
  }
});

import { renderToStaticMarkup } from "react-dom/server";
import { ProjectResults } from "../src/ui/search/SidebarResults";
import { afterEach, expect, test } from "bun:test";
import { displayLanguage } from "../src/contract/appearance";
import { projectLabel, english, requestError, setLanguage, translate } from "../src/ui/language";
import { group } from "../src/ui/time";
import { prototypeDatabaseRecovery, shellLanguage } from "../src/main/shell-language";

afterEach(() => setLanguage("ja"));

test("assignment labels distinguish clearing from a real project in either language", () => {
  for (const locale of ["ja","en"] as const) {
    setLanguage(locale);
    const name = translate("未分類");
    expect(projectLabel(null)).toBe(name);
    expect(projectLabel(name)).not.toBe(name);
    expect(projectLabel(projectLabel(name))).not.toBe(projectLabel(name));
    expect(projectLabel("Lab")).toBe("Lab");
  }
});

test("request failures translate known messages without rewriting details from a provider", () => {
  const failure=new Error("カレンダーで予定を開けませんでした。");
  expect(requestError(failure)).toBe(failure.message);
  setLanguage("en");
  expect(requestError(new Error(String(failure)))).toBe("Could not open the event in Calendar.");
  expect(requestError("constructor")).toBe("constructor");
  expect(requestError(new Error("Calendar: 123"))).toBe("Calendar: 123");
});

test.each([undefined, "0123456789abcdef"])("startup explains recovery in both languages for profile %s", profile => {
  const message = prototypeDatabaseRecovery(profile);
  const [ja, en] = message.split("\n\n");
  const step = profile ? "bun run dev --reset-db" : "~/Library/Application Support/Dahlia Bun";
  expect(ja).toContain(step);
  expect(ja).toContain("旧ビルド");
  expect(en).toContain(step);
  expect(en).toContain("earlier build");
  expect(message).not.toContain(profile ? "Application Support" : "--reset-db");
});

test("native labels follow the main window's system language unless explicitly overridden", () => {
  const shell = shellLanguage("system");
  expect(shell.setSystem("ja")).toBe(true);
  expect(shell.text("録音を停止")).toBe("録音を停止");
  shell.setChoice("en");
  expect(shell.text("録音を停止")).toBe("Stop recording");
  expect(shell.text("マイクを再開")).toBe("Resume microphone");
  expect(shell.text("Mac の音声を再開")).toBe("Resume Mac audio");
  expect(shell.setSystem("ja")).toBe(false);
  setLanguage("ja");
  expect(shell.text("キャンセル")).toBe("Cancel");
  shell.setChoice("system");
  expect(shell.text("キャンセル")).toBe("キャンセル");
});

test("system chooses the first supported language, explicit choices win", () => {
  expect(displayLanguage("system", ["fr", "ja-JP", "en-US"])).toBe("ja");
  expect(displayLanguage("system", ["en_GB", "ja"])).toBe("en");
  expect(displayLanguage("system", ["fr"])).toBe("en");
  expect(displayLanguage("ja", ["en"])).toBe("ja");
  expect(displayLanguage("en", ["ja"])).toBe("en");
});

test("localized messages keep placeholders and do not reinterpret user text", () => {
  for (const [message, translation] of Object.entries(english)) {
    const placeholders = (value: string) => value.match(/\{\d+\}/g)?.sort() ?? [];
    expect(placeholders(translation), message).toEqual(placeholders(message));
    expect(translation, message).not.toMatch(/[ぁ-んァ-ン一-龠]/);
  }
  const title = "録音 {1} $&";
  const now = new Date();
  setLanguage("en");
  expect(translate("「{0}」に保存しました", title)).toBe(`Saved to “${title}”`);
  expect(group(now.getTime(), now)).toBe("Today");
  setLanguage("ja");
  expect(translate("「{0}」に保存しました", title)).toBe(`「${title}」に保存しました`);
  expect(group(now.getTime(), now)).toBe("今日");
});

test("project search results distinguish a real Unassigned project from the virtual list", () => {
  setLanguage("en");
  const view = ProjectResults({items:[{id:"one",name:"Unassigned",matchText:"assigned"}],open:()=>{}});
  expect(renderToStaticMarkup(view)).toContain('aria-description="&quot;Unassigned&quot;"');
});

import { expect, test } from "bun:test";
import type { Filter } from "../src/contract/library";
import { dayBoundary, localDate } from "../src/ui/local-date";
import { currentPreset, recentDays } from "../src/ui/search/search-dates";
import { hasFilters, qualifiers, resolveQualifiers } from "../src/ui/search/search-qualifiers";

const projects = [{id: "dev", name: "開発"}, {id: "new", name: "新規 事業"}, {id: "one", name: "ＡＢＣ"}, {id: "two", name: "abc"}];
const tags = ["契約 更新", "Design", "見積"];

function parse(query: string, enter = false, filter: Filter = {}) {
  return resolveQualifiers({...filter, query}, qualifiers(query, enter), projects, tags);
}

test("search turns complete qualifiers into chips, leaving terminal bare words editable until confirmed", () => {
  expect(parse("project:開発")).toBeUndefined();
  expect(parse("project:開発", true)).toEqual({query: "", project: undefined, projects: ["dev"]});
  expect(parse('project:"新規 事業"')).toMatchObject({query: "", projects: ["new"]});
  expect(parse('project:{DEV} TAG:"契約 更新" 予算 tag:ＤＥＳＩＧＮ ')).toMatchObject({query: "予算", projects: ["dev"], tags: ["契約 更新", "Design"]});
  expect(parse('朝会 project:{dev} tag:見積 夕会 tag:Design')).toMatchObject({query: "朝会 夕会 tag:Design", projects: ["dev"], tags: ["見積"]});
  expect(parse('tag:見積 project:開発 tag:Design ', false, {project: "new", tags: ["Design"]}))
    .toEqual({query: "", project: undefined, projects: ["new", "dev"], tags: ["Design", "見積"]});
});

test("partial, ambiguous, nonexistent and invalid tokens stay in free text", () => {
  for (const query of ['project:"開発', "project:{開発}", "project:ABC", "project:未知", "xproject:開発", 'tag:"Design"extra',
    "tag:未登録", "after:2026-02-29", "after:2024-13-01", "before:0000-01-01", "before:2025-2-3"]) {
    expect(parse(query, true)).toBeUndefined();
  }
  expect(parse('tag:未知 project:abc project:{one} before:2026-02-30 '))
    .toMatchObject({projects: ["one"], query: "tag:未知 project:abc before:2026-02-30"});
  expect(hasFilters({query: "単語", tags: [], projects: []})).toBeFalse();
  expect(hasFilters({from: 0})).toBeTrue();
});

test("typed bounds are inclusive/exclusive, the date picker includes its last day, and presets use local calendar days", () => {
  expect(parse("after:2024-02-28 after:2024-02-29 before:2024-03-01 ")).toEqual({query: "",
    from: new Date(2024, 1, 29).getTime(), until: new Date(2024, 2, 1).getTime()});
  expect(dayBoundary("2024-02-29", true)).toBe(dayBoundary("2024-03-01"));
  expect(localDate(dayBoundary("2024-02-29"))).toBe("2024-02-29");
  const today = new Date(2026, 2, 10, 18, 30);
  const week = recentDays(7, today);
  expect(week).toEqual({from: new Date(2026, 2, 4).getTime(), until: new Date(2026, 2, 11).getTime()});
  expect(currentPreset(week, today)).toBe(7);
  expect(currentPreset(week, new Date(2026, 2, 11))).toBeUndefined();
  expect(recentDays(30, today).from).toBe(new Date(2026, 1, 9).getTime());
  expect(recentDays(1, today).from).toBe(new Date(2026, 2, 10).getTime());
});

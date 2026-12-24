import { expect, test } from "bun:test";
import { projectPageSize, unassigned } from "../src/contract/library";
import { defaultProjectAppearance } from "../src/contract/project-appearance";
import { projectRevision, projectTool } from "../src/main/project-tools";
import { catalogItems } from "../src/ui/projects/catalog";
import { monthCells, monthStart } from "../src/ui/projects/month";
import { backupFixture } from "./fixtures/backup";
import { LibraryFixture } from "./fixtures/library";

const appearance = {icon: "science", color: "blue"} as const;
const input = {name: "研究開発", instructions: "要点", appearance};

test("catalog pins survive reopening, sort before other projects and never affect the project revision", () => {
  using fixture = new LibraryFixture();
  const names = ["開発 10", "開発 2", "開発 1", "Lab"];
  const ids = names.map(name => fixture.store.library.project({...input, name}));
  const pinned = ids[0]!;
  const project = fixture.store.library.projects().find(item => item.id === pinned)!;
  const latest = ids[1]!, oldest = ids[2]!;
  const activity = [{id: latest, count: 2, latest: 100}, {id: oldest, count: 1, latest: 50}];
  fixture.store.library.pinProject({id: pinned, pinned: true});
  const {library} = fixture.reopen();
  const projects = library.projects();
  expect(projects.find(item => item.pinned)).toEqual({...project, pinned: true});
  expect(projectRevision(projects.find(item => item.pinned)!)).toBe(projectRevision(project));
  const sort = (view: Parameters<typeof catalogItems>[2]) => catalogItems(projects, activity, view, "ja").map(item => item.project.name);
  expect(sort({page: "projects"})).toEqual(["開発 10", "開発 2", "開発 1", "Lab"]);
  expect(sort({page: "projects", ascending: true})).toEqual(["開発 10", "開発 1", "開発 2", "Lab"]);
  expect(sort({page: "projects", query: " ＬＡＢ "})).toEqual(["Lab"]);
  expect(sort({page: "projects", query: "開発", sort: "name", ascending: true})).toEqual(["開発 10", "開発 1", "開発 2"]);
  library.pinProject({id: pinned, pinned: false});
  expect(library.projects().some(item => item.pinned)).toBe(false);
  expect(() => library.pinProject({id: "unknown", pinned: true})).toThrow();
  expect(() => library.pinProject({id: pinned, pinned: 1 as never})).toThrow();
});

test("calendar weeks use local dates, pad adjacent months and navigate from the first rather than the 31st", () => {
  const start = monthStart(new Date(2024, 0, 31, 23, 30).getTime(), 1);
  expect(start).toBe(new Date(2024, 1, 1).getTime());
  expect(monthStart(start, -2)).toBe(new Date(2023, 11, 1).getTime());
  const leapDay = {day: 29, count: 5, meetings: []};
  const weeks = monthCells(start, [leapDay], 1);
  expect(weeks).toHaveLength(35);
  expect(weeks[0]).toMatchObject({inMonth: false, date: new Date(2024, 0, 29)});
  expect(weeks.filter(cell => cell.inMonth)).toHaveLength(29);
  expect(weeks.filter(cell => cell.entry)).toEqual([{date: new Date(2024, 1, 29), entry: leapDay, inMonth: true}]);
  expect(weeks.at(-1)).toMatchObject({inMonth: false, date: new Date(2024, 2, 3)});
  const march = monthCells(monthStart(start, 1), [], 0);
  expect(march).toHaveLength(42);
  expect(march.filter(cell => cell.inMonth).every(({date}, index) => date.getTime() === new Date(2024, 2, index + 1).getTime())).toBe(true);
});

test("project appearance persists, rejects stale edits and deletes, and stays local during an AI rename", () => {
  using fixture = new LibraryFixture();
  const id = fixture.store.library.project(input);
  const store = fixture.reopen();
  const {library} = store;
  const expected = {id, ...input};
  expect(library.projects()).toEqual([expected]);
  expect(library.recents().projects).toEqual([expected]);
  const revision = projectRevision(expected);
  const result = projectTool(store, () => {}, "get_project", {project_id: id}, true);
  expect(JSON.stringify(result)).not.toContain("science");
  library.project({...expected, expected, appearance: {...appearance, color: "pink"}});
  expect(() => library.project({...expected, expected})).toThrow("変更されました");
  expect(() => library.removeProject(id, expected)).toThrow("変更されました");
  projectTool(store, () => {}, "update_project", {project_id: id, revision, name: "Lab"}, true);
  const renamed = library.projects()[0]!;
  expect(renamed).toMatchObject({name: "Lab", appearance: {icon: "science", color: "pink"}});
  library.project({...renamed, expected: renamed, appearance: defaultProjectAppearance});
  expect(library.projects()).toEqual([{id, name: "Lab", instructions: "要点"}]);
  expect(() => library.project({...input, name: "invalid", appearance: {...appearance, color: "url" as never}})).toThrow();
  expect(library.projects()).toHaveLength(1);
  library.organize({id: fixture.id, projectId: id});
  library.removeProject(id, library.projects()[0]);
  expect(library.metadata(fixture.id).projectId).toBeNull();
  expect(library.projects()).toEqual([]);
});

test("restore remaps appearances, rolls back invalid palettes and accepts format 10", async () => {
  using fixture = new LibraryFixture();
  const {store, root} = fixture;
  const id = store.library.project(input);
  store.library.pinProject({id, pinned: true});
  store.library.organize({id: fixture.id, projectId: id});
  const generation = await store.backups.create();
  const snapshot = backupFixture(root, generation);
  await store.backups.restore(generation);
  const copy = store.library.projects().find(item => item.id !== id)!;
  expect(copy.appearance).toEqual(appearance);
  expect(copy.pinned).toBeUndefined();
  expect(store.library.projects().find(item => item.id === id)?.pinned).toBe(true);
  expect(store.library.projectActivity().find(item => item.id === copy.id)?.count).toBe(1);
  await snapshot.rewrite("UPDATE project_appearances SET icon='bad'");
  await expect(store.backups.restore(generation)).rejects.toThrow();
  expect(store.library.projects()).toHaveLength(2);
  await snapshot.downgrade(10);
  await store.backups.restore(generation);
  expect(store.library.projects().filter(item => !item.appearance)).toHaveLength(1);
});

test("project month and daily pages share first recording dates, exclude trash and retain a complete count beyond previews", () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {library} = store;
  const id = library.project(input);
  const second = library.project({...input, name: "Other"});
  const month = new Date(2024, 1, 1).getTime();
  const day = new Date(2024, 1, 29).getTime();
  const next = new Date(2024, 2, 1).getTime();
  const create = (created: number) => {
    const key = crypto.randomUUID();
    store.materialize({id: key, title: "打合せ", note: "", created});
    library.organize({id: key, projectId: id});
    return key;
  };
  create(month - 1);
  create(month);
  create(next);
  const trash = create(day);
  library.organize({id: trash, trashed: true});
  for (let index = 0; index < projectPageSize; index++) create(day + index);
  library.organize({id: fixture.id, projectId: id});
  for (const time of [next - 1, next + 10]) {
    const {recording} = store.beginRecording(fixture.id);
    store.recordings.started(recording, time);
    store.recordings.finish(recording, "finished");
  }
  const days = library.projectMonth({id, month});
  expect(days.map(item => [item.day, item.count, item.meetings.length])).toEqual([[1, 1, 1], [29, projectPageSize + 1, 3]]);
  const first = library.projectMeetings({id, day, offset: 0});
  expect(first.more).toBe(true);
  expect(days[1]!.meetings).toEqual(first.items.slice(0, 3));
  expect(first.items[0]).toEqual({id: fixture.id, title: "朝会", date: next - 1});
  const last = library.projectMeetings({id, day, offset: projectPageSize});
  expect(last.more).toBe(false);
  expect(last.items.map(item => item.date)).toEqual([day]);
  expect(library.projectMeetings({id, offset: 0}).items[0]?.date).toBe(next);
  expect(library.projectActivity()).toContainEqual({id, count: projectPageSize + 4, latest: next});
  expect(library.projectMonth({id: second, month})).toEqual([]);
  expect(library.projectMonth({id: "other", month})).toEqual([]);
  expect(() => library.projectMonth({id, month: day})).toThrow();
  expect(() => library.projectMeetings({id, day: day + 1, offset: 0})).toThrow();
  expect(() => library.projectMeetings({id, offset: -1})).toThrow();
});

test("unassigned list and calendar reflect moves, trash and project deletion", () => {
  using fixture = new LibraryFixture();
  const {store,id,other} = fixture;
  const {library} = store;
  const projectId = library.project(input);
  const list = () => library.projectMeetings({id:unassigned,offset:0}).items.map(item => item.id);
  const month = monthStart(1000);
  expect(list()).toEqual([other,id]);
  library.organize({id,projectId,expectedProjectId:null});
  expect(() => library.organize({id,projectId:null,expectedProjectId:null})).toThrow("所属");
  expect(list()).toEqual([other]);
  library.organize({id:other,trashed:true});
  expect(list()).toEqual([]);
  library.removeProject(projectId);
  expect(list()).toEqual([id]);
  expect(library.projectMonth({id:unassigned,month})[0]?.meetings.map(item => item.id)).toEqual([id]);
});

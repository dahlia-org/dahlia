import type { Database } from "bun:sqlite";
import type { LibraryRequests, Project } from "../contract/library";
import { checkedAppearance, defaultProjectAppearance, type ProjectAppearance } from "../contract/project-appearance";

type ProjectRow = Pick<Project, "id" | "name" | "instructions"> & {icon: string | null; color: string | null; pinned: number};
const select = `SELECT p.id,p.name,p.instructions,a.icon,a.color,pin.project IS NOT NULL AS pinned FROM projects p
  LEFT JOIN project_appearances a ON a.project=p.id LEFT JOIN project_pins pin ON pin.project=p.id`;

function project({id, name, instructions, icon, color, pinned}: ProjectRow): Project {
  const item: Project = {id, name, instructions};
  if (icon !== null) item.appearance = checkedAppearance({icon, color});
  if (pinned) item.pinned = true;
  return item;
}

export function readProjects(db: Database, workspace: string, recent = false) {
  const scope = recent ? "JOIN recent_projects r ON r.id=p.id WHERE p.workspace=? ORDER BY r.position DESC LIMIT 5"
    : "WHERE p.workspace=? ORDER BY p.name";
  return db.query<ProjectRow, [string]>(`${select} ${scope}`).all(workspace).map(project);
}

export function setProjectPin(db: Database, workspace: string, {id, pinned}: LibraryRequests["pinProject"]["params"]) {
  if (typeof pinned !== "boolean" || typeof id !== "string" || !db.query<{"1":number}, [string,string]>("SELECT 1 FROM projects WHERE workspace=? AND id=?").get(workspace, id)) {
    throw new Error("プロジェクトが見つかりません。");
  }
  if (pinned) db.run<[string]>("INSERT OR IGNORE INTO project_pins(project) VALUES(?)", [id]);
  else db.run<[string]>("DELETE FROM project_pins WHERE project=?", [id]);
}

function checkProject(db: Database, workspace: string, id: string, expected?: Project, checkAppearance = true) {
  if (!expected) return;
  const row = db.query<ProjectRow, [string,string]>(`${select} WHERE p.workspace=? AND p.id=?`).get(workspace, id);
  if (!row || id !== expected.id || row.name !== expected.name || row.instructions !== expected.instructions ||
      (checkAppearance && (row.icon !== (expected.appearance?.icon ?? null) || row.color !== (expected.appearance?.color ?? null)))) {
    throw new Error("プロジェクトが変更されました。開き直してください。");
  }
}

function saveAppearance(db: Database, id: string, appearance: ProjectAppearance) {
  const {icon, color} = checkedAppearance(appearance);
  if (icon === defaultProjectAppearance.icon && color === defaultProjectAppearance.color) {
    db.run<[string]>("DELETE FROM project_appearances WHERE project=?", [id]);
  } else {
    db.run<[string,string,string]>(`INSERT INTO project_appearances(project,icon,color) VALUES (?,?,?)
      ON CONFLICT(project) DO UPDATE SET icon=excluded.icon,color=excluded.color`, [id, icon, color]);
  }
}

export function writeProject(db: Database, workspace: string, input: LibraryRequests["project"]["params"]) {
  const {id, name, instructions, expected, appearance} = input;
  if (typeof name !== "string" || !name.trim() || name.length > 120 || typeof instructions !== "string") {
    throw new Error("プロジェクト名または指示を確認してください。");
  }
  return db.transaction(() => {
    const key = id ?? crypto.randomUUID();
    if (db.query<{"1":number}, [string,string,string]>("SELECT 1 FROM projects WHERE workspace=? AND name=? AND id<>?").get(workspace, name.trim(), key)) {
      throw new Error("同じ名前のプロジェクトがあります。");
    }
    if (id === undefined) {
      db.run<[string,string,string,string]>("INSERT INTO projects(id,workspace,name,instructions) VALUES (?,?,?,?)", [key, workspace, name.trim(), instructions]);
    } else {
      checkProject(db, workspace, id, expected, appearance !== undefined);
      if (!db.run<[string,string,string,string]>("UPDATE projects SET name=?,instructions=? WHERE workspace=? AND id=?",
        [name.trim(), instructions, workspace, id]).changes) throw new Error("プロジェクトが見つかりません。");
    }
    if (appearance !== undefined) saveAppearance(db, key, appearance);
    return key;
  })();
}

export function deleteProject(db: Database, workspace: string, id: string, expected?: Project) {
  db.transaction(() => {
    checkProject(db, workspace, id, expected);
    db.run<[string,string]>("DELETE FROM projects WHERE id=? AND workspace=?", [id, workspace]);
  })();
}

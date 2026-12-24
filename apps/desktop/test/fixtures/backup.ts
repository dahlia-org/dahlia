import { Database } from "bun:sqlite";
import { join } from "node:path";

export function backupFixture(root:string, generation:string) {
  const directory = join(root, "Backups", generation);
  const path = join(directory, "database.sqlite");
  const manifest = Bun.file(join(directory, "manifest.json"));
  async function rewrite(statement:string, format?:number) {
    const values = await manifest.json();
    const snapshot = new Database(path);
    try { snapshot.exec(statement); } finally { snapshot.close(); }
    const sha256 = Bun.SHA256.hash(await Bun.file(path).bytes(), "hex");
    await Bun.write(manifest, JSON.stringify({...values, format:format ?? values.format, sha256}));
  }
  async function downgrade(format:number) {
    const previous = (await manifest.json()).format;
    const changes = [
      [12,"CREATE TABLE meeting_projects AS SELECT id meeting,project_id project FROM meetings WHERE project_id IS NOT NULL; ALTER TABLE meetings DROP COLUMN project_id"],
      [11,"DROP TABLE project_appearances"],
      [10,"ALTER TABLE calendar_links DROP COLUMN attendees"],
      [9,"DROP TABLE summary_documents; DROP TABLE meeting_labels"],
      [8,"DROP TABLE shot_analysis"],
      [7,"DROP TABLE summary_requests"],
      [6,"DROP TABLE summary_efforts"],
    ] as const;
    const statements = changes.filter(([added]) => added <= previous && added > format).map(([,sql]) => sql);
    await rewrite(statements.join(";"), format);
  }
  return {rewrite, downgrade, manifest};
}

import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { Utterance } from "../contract/media";

export function appendTranscriptRevision(db: Database, recording: string, lines: Utterance[], created: number | null) {
  const id = crypto.randomUUID();
  db.run<[string,string]>("INSERT OR IGNORE INTO transcripts(id, recording) VALUES (?, ?)", [crypto.randomUUID(), recording]);
  db.run<[string,number|null,InputId<"recording">]>(`INSERT INTO transcript_revisions(id, transcript, created)
          SELECT ?, id, ? FROM transcripts WHERE recording = ?`, [id, created, recording]);
  const insert = db.query<never, [string,string,number,string|null,number|null,number|null,string]>("INSERT INTO transcript_segments VALUES (?, ?, ?, ?, ?, ?, ?)");
  lines.forEach((line, index) => insert.run(crypto.randomUUID(), id, index, line.source, line.startMs, line.endMs, line.text));
  db.run<[string|null,InputId<"recording">]>("UPDATE transcripts SET current_revision = ? WHERE recording = ?", [id, recording]);
  return id;
}

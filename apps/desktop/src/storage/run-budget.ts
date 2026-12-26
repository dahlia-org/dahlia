import type { Database } from "bun:sqlite";

export function chargeRun(db:Database,parent:string,attempt:string) {
  return !!db.run<[string,string]>(`INSERT INTO run_budgets(parent,attempt,used) VALUES(?,?,2)
    ON CONFLICT(parent,attempt) DO UPDATE SET used=used+1 WHERE used<12`,[parent,attempt]).changes;
}

export function requireRunBudget(db:Database,parent:string,attempt:string) {
  if (!chargeRun(db,parent,attempt)) throw new Error("Run limit reached for this request");
}

import { expect, test } from "bun:test";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

test("summary stages follow the actual model calls, exclude chat, and disappear after saving", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const vision = Promise.withResolvers<string>();
  const writing = Promise.withResolvers<string>();
  const {service} = assistantService(store, input => input.images ? vision.promise : writing.promise);
  const api = service.requests(key => store.requireMeeting(key));
  store.addShot(id, new Uint8Array([1, 2]), 2000);
  store.preferences.save({...store.preferences.read(), imageProvider:"fixture", imageModel:"vision", summaryImages:true});
  const summary = api.generate({id, operation:"summary", base:null, prompt:""});
  const chat = api.generate({id:other, operation:"chat", prompt:"test"});
  await Bun.sleep(0);
  const [task] = service.summaryActivity().summaries;
  expect(task.runId).toBe(service.state(id).generationRunId!);
  expect(service.summaryActivity().summaries).toEqual([{id,runId:expect.any(String),stage:"images",batch:false}]);
  vision.resolve('{"indices":[1],"descriptions":["解析結果"]}');
  await Bun.sleep(0);
  expect(service.summaryActivity().summaries).toMatchObject([{id,stage:"writing"}]);
  writing.resolve("done");
  await Promise.all([summary, chat]);
  expect(service.summaryActivity().summaries).toEqual([]);
  expect(store.documents.read({id,kind:"summary"}).body).toBe("done");
});

test("a stopped summary never saves a late answer or cancels a new attempt", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  let answer = Promise.withResolvers<string>();
  const {service} = assistantService(store, () => answer.promise);
  const api = service.requests(key => store.requireMeeting(key));
  const request = {id, operation:"summary", base:null, prompt:""} as const;
  const initial = api.generate(request);
  await Bun.sleep(0);
  const first = service.summaryActivity().summaries[0];
  api.interrupt({id:other,runId:first.runId});
  api.dismissSummaryTask(first);
  expect(service.summaryActivity().summaries[0].stage).toBe("writing");
  api.interrupt({id,runId:first.runId});
  expect(service.summaryActivity().summaries[0].stage).toBe("stopping");
  answer.resolve("late");
  await expect(initial).rejects.toThrow("要約を中止しました");
  expect(store.documents.read({id,kind:"summary"}).history).toHaveLength(0);
  expect(service.summaryActivity().summaries).toEqual([{...first,stage:"stopped"}]);
  answer = Promise.withResolvers<string>();
  const retry = api.generate(request);
  await Bun.sleep(0);
  api.interrupt({id,runId:first.runId});
  expect(service.summaryActivity().summaries).toMatchObject([{id,stage:"writing"}]);
  answer.reject(new Error("private provider detail"));
  await expect(retry).rejects.toThrow("private provider detail");
  api.dismissSummaryTask(first);
  const failed = service.summaryActivity().summaries[0];
  expect(failed).toEqual({id,runId:expect.any(String),stage:"failed",batch:false});
  expect(failed.runId).not.toBe(first.runId);
  api.dismissSummaryTask(failed);
  expect(service.summaryActivity().summaries).toEqual([]);
});

test("canceling an automatic summary does not leave a meeting failure or save a late result", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const answer = Promise.withResolvers<string>();
  const {service, errors} = assistantService(store, () => answer.promise);
  service.afterTranscript(id, store.preferences.recording());
  await Bun.sleep(0);
  const [task] = service.summaryActivity().summaries;
  service.requests(key => store.requireMeeting(key)).interrupt({id,runId:task.runId});
  answer.resolve("late");
  await Bun.sleep(0);
  expect(service.summaryActivity().summaries).toEqual([{...task,stage:"stopped"}]);
  expect(errors.list(id)).toEqual([]);
  expect(store.documents.current({id,kind:"summary"})).toBeNull();
  expect(service.busy).toBeFalse();
});

test("automatic summaries retain only the latest twelve unsuccessful meetings without blocking further work", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {service} = assistantService(store, async () => { throw new Error("offline"); });
  const ids = Array.from({length:14}, () => crypto.randomUUID());
  for (const id of ids) {
    store.materialize({id, title:"Test", created:1000, note:"test"});
    service.afterTranscript(id, store.preferences.recording());
    await Bun.sleep(0);
  }
  expect(service.summaryActivity().summaries.map(task => task.id)).toEqual(ids.slice(-12).reverse());
  expect(service.busy).toBeFalse();
});

import { expect, test } from "bun:test";
import { storageUsage } from "../src/main/storage-usage";

const result={recordings:1,database:2,backups:3,ai:4,other:5};

test("dashboard requests share one scan and reuse the successful snapshot for the app session",async()=>{
  const scan=Promise.withResolvers<typeof result>();
  let calls=0;
  const measure=storageUsage(()=>{calls++;return scan.promise;});
  const first=measure();
  const second=measure();
  expect(first).toBe(second);
  expect(calls).toBe(1);
  scan.resolve(result);
  expect(await first).toEqual(result);
  expect(await second).toEqual(result);
  expect(measure()).toBe(first);
  expect(await measure()).toEqual(result);
  expect(calls).toBe(1);
});

test("failed scans release the shared request and allow retry",async()=>{
  let scan=Promise.withResolvers<typeof result>();
  let calls=0;
  const measure=storageUsage(()=>{calls++;return scan.promise;});
  const first=measure();
  const second=measure();
  expect(first).toBe(second);
  const failed=Promise.allSettled([first,second]);
  const reason=new Error("scan failed");
  scan.reject(reason);
  expect(await failed).toEqual([{status:"rejected",reason},{status:"rejected",reason}]);
  scan=Promise.withResolvers<typeof result>();
  const retry=measure();
  expect(calls).toBe(2);
  scan.resolve(result);
  expect(await retry).toEqual(result);
});

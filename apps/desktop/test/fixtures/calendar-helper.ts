#!/usr/bin/env bun
import { createInterface } from "node:readline";
import { join } from "node:path";

const lines=createInterface({input:process.stdin})[Symbol.asyncIterator]();
const request=JSON.parse((await lines.next()).value!);
if (process.argv[2]==="calendar-preview") {
  console.log(JSON.stringify({calendar:{id:request.calendarID,title:"Work",writable:true},revision:"original"}));
} else if (process.argv[2]==="calendar-commit") {
  process.stdout.write("orig");
  await Bun.sleep(1);
  console.log("inal");
  if ((await lines.next()).value!=="commit") process.exit(1);
  if (request.calendarID==="changed") {
    console.log("changed");
    process.exit(1);
  }
  await Bun.write(join(import.meta.dir,"committed"),JSON.stringify(request));
  console.log(request.calendarID==="unconfirmed" ? "unknown" : "saved");
} else process.exit(1);

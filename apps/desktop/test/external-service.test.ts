import { expect, test } from "bun:test";
import { googleDriveService } from "../src/contract/gateway";
import { serviceCatalog } from "../src/ui/useExternalService";

const calendar = "system.ai.google_calendar";
const first = {host:"first.cloud.databricks.com", services:[calendar,googleDriveService]};
const second = {host:"second.cloud.databricks.com", services:[googleDriveService]};
const drive = {host:first.host, service:googleDriveService};

test("chat selects nothing by default and keeps the exact workspace and service after reordering",()=>{
  expect(serviceCatalog([second],undefined).choice).toBeUndefined();
  const catalog=serviceCatalog([second,first],drive);
  expect(catalog.options).toHaveLength(3);
  expect(catalog.choice).toEqual(drive);
  expect(serviceCatalog([],undefined).options).toEqual([]);
});

test("another workspace or a restored service never silently replaces a removed selection",()=>{
  const disabled=serviceCatalog([{...first,services:[calendar]},second],drive);
  expect(disabled.choice).toBe("removed");
  expect(serviceCatalog([second],drive).choice).toBe("removed");
  expect(serviceCatalog([first],disabled.choice).choice).toBe("removed");
  expect(serviceCatalog([first],undefined).choice).toBeUndefined();
});

test("Docs lists only Drive and rejects an unrelated service on the same workspace",()=>{
  const catalog=serviceCatalog([first],{host:first.host,service:calendar},googleDriveService);
  expect(catalog.options).toEqual([drive]);
  expect(catalog.choice).toBe("removed");
  expect(serviceCatalog([first],drive,googleDriveService).choice).toEqual(drive);
});

import { expect, test } from "bun:test";
import { gatewayHost, workspaceAddressHost } from "../src/contract/gateway";

test("Databricks account input keeps only the workspace host",()=>{
  const host="fixture.cloud.databricks.com";
  for (const address of [host,` https://${host.toUpperCase()}/ml/ai-gateway?o=123#models `,`${host}?o=123`,`${host}#home`,`https://${host}:443/sql`]) {
    expect(workspaceAddressHost(address)).toBe(host);
  }
  expect(workspaceAddressHost("https://adb-123.azuredatabricks.net/sql")).toBe("adb-123.azuredatabricks.net");
  expect(workspaceAddressHost("fixture.gcp.databricks.com/path")).toBe("fixture.gcp.databricks.com");
  expect(()=>gatewayHost(`${host}/sql`)).toThrow();
});

test("a workspace page must have an allowed HTTPS authority",()=>{
  const host="fixture.cloud.databricks.com";
  for (const address of [`http://${host}/`, `https://user@${host}`,`${host}@example.org/`,`${host}.example.org/`,`${host}:80/`,`https://example.org/?host=${host}`,`${host}\\@example.org`]) {
    expect(()=>workspaceAddressHost(address)).toThrow();
  }
});

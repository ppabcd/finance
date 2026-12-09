import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";

// The app uploads exactly the files BundledWorker lists; a module missing from that list breaks deploys.
test("the app bundles every Worker module", () => {
  const swift = readFileSync(new URL("../../Sources/Finance/Relay/Setup/CloudflareResources.swift", import.meta.url), "utf8");
  const listed = JSON.parse(/static let filenames = (\[[^\]]*\])/.exec(swift)[1]).sort();
  const modules = readdirSync(new URL("../src/", import.meta.url)).filter((name) => name.endsWith(".js")).sort();
  assert.deepEqual(listed, modules);
});

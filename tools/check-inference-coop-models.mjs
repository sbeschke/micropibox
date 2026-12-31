#!/usr/bin/env node
// Check guest/providers/inference-coop/models.json against the co-op gateway.
//
// The gateway's GET /v1/models lists the model ids it serves, but nothing else:
// every entry is {id, object, created, owned_by}. Context windows, image input,
// reasoning levels and prices are only published on
// https://docs.inference.coop/guides/models/, so the file stays hand-written and
// this script only checks that the ids still line up. It reads the key the way
// micropibox does (INFERENCE_COOP_API_KEY, else the keyring item that
// `micropibox --store-key` writes) and never prints it.
//
//   node tools/check-inference-coop-models.mjs               # ask the gateway
//   node tools/check-inference-coop-models.mjs --from F     # replay a saved body
//
// Exit codes: 0 in sync, 1 drift or an unusable models.json, 2 cannot ask.
import { readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolve(HERE, "..");
const DEFAULT_MODELS = join(REPO_ROOT, "guest", "providers", "inference-coop", "models.json");

// Models the gateway lists that pi cannot carry in models.json: embeddings,
// speech, image generation. pi has exactly three model types (chat, image,
// classifier) and its image APIs are OpenRouter-only, so these stay unpinned on
// purpose. A new id that shows up here is a decision to make, not a bug: teach
// this list why it cannot be pinned, or pin it.
const NOT_PINNABLE = new Set([
  // embeddings
  "greenpt/green-embeddings",
  "greenpt/qwen3-embedding-8b",
  "tinfoil/qwen-embed-text",
  "tinfoil/nomic-embed-text",
  // speech to text / text to speech
  "tinfoil/whisper-large-v3-turbo",
  "tinfoil/voxtral-small-24b",
  "tinfoil/voxtral-tts",
  // image generation
  "regolo/qwen-image",
]);

function usage(code, message) {
  if (message) process.stderr.write(`check-inference-coop-models: ${message}\n`);
  process.stderr.write("usage: node tools/check-inference-coop-models.mjs [--from FILE] [--models FILE] [--json]\n");
  process.exit(code);
}

const args = process.argv.slice(2);
let fromFile = null;
let modelsPath = DEFAULT_MODELS;
let asJson = false;
for (let i = 0; i < args.length; i++) {
  const arg = args[i];
  if (arg === "--from" || arg === "--models") {
    const value = args[++i];
    if (!value) usage(2, `${arg} needs a path`);
    if (arg === "--from") fromFile = value;
    else modelsPath = value;
  } else if (arg === "--json") asJson = true;
  else if (arg === "-h" || arg === "--help") usage(0);
  else usage(2, `unknown argument '${arg}'`);
}

// --- the pinned list -------------------------------------------------------
let doc;
try {
  doc = JSON.parse(readFileSync(modelsPath, "utf8"));
} catch (error) {
  fail([`cannot read ${modelsPath}: ${error.message}`]);
}
const provider = doc?.providers?.["inference-coop"];
if (!provider || !Array.isArray(provider.models)) {
  fail([`${modelsPath} has no providers["inference-coop"].models array`]);
}

const problems = [];
const pinned = [];
const seen = new Set();
for (const [index, model] of provider.models.entries()) {
  const where = `models[${index}]${model?.id ? ` (${model.id})` : ""}`;
  if (typeof model?.id !== "string" || model.id === "") {
    problems.push(`${where}: no id`);
    continue;
  }
  if (seen.has(model.id)) problems.push(`${where}: duplicate id`);
  seen.add(model.id);
  pinned.push(model.id);
  if (typeof model.name !== "string" || model.name === "") problems.push(`${where}: no name`);
  if (!Number.isInteger(model.contextWindow) || model.contextWindow < 1) {
    problems.push(`${where}: contextWindow must be a positive integer`);
  }
  if (model.input && !model.input.every((kind) => kind === "text" || kind === "image")) {
    problems.push(`${where}: input may only contain "text" and "image"`);
  }
  if (model.reasoning === true) {
    const map = model.thinkingLevelMap;
    if (map !== undefined) {
      for (const [level, value] of Object.entries(map)) {
        if (value !== null && typeof value !== "string") {
          problems.push(`${where}: thinkingLevelMap.${level} must be a string or null`);
        }
      }
    }
  }
  if (model.cost) {
    for (const field of ["input", "output", "cacheRead", "cacheWrite"]) {
      if (typeof model.cost[field] !== "number") problems.push(`${where}: cost.${field} must be a number`);
    }
  }
}

// --- the gateway's list ----------------------------------------------------
let served;
if (fromFile) {
  const body = JSON.parse(readFileSync(fromFile, "utf8"));
  served = idsOf(body, fromFile);
} else {
  const key = apiKey();
  const baseUrl = provider.baseUrl ?? "https://gateway.inference.coop/v1";
  const url = `${baseUrl.replace(/\/$/, "")}/models`;
  let body;
  try {
    body = execFileSync(
      "curl",
      ["-sS", "-m", "20", "-H", `Authorization: Bearer ${key}`, url],
      { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] },
    );
  } catch (error) {
    usage(2, `cannot reach ${url}: ${error.message}`);
  }
  try {
    served = idsOf(JSON.parse(body), url);
  } catch {
    usage(2, `${url} did not return a JSON model list (is the key valid?)`);
  }
}

function idsOf(body, source) {
  const list = Array.isArray(body) ? body : body?.data;
  if (!Array.isArray(list)) throw new Error(`${source} has no "data" array`);
  return list.map((model) => model?.id).filter((id) => typeof id === "string");
}

function apiKey() {
  const fromEnv = process.env.INFERENCE_COOP_API_KEY;
  if (fromEnv) return fromEnv;
  try {
    const key = execFileSync("secret-tool", ["lookup", "service", "inference-coop"], {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "ignore"],
    }).trim();
    if (key) return key;
  } catch {
    // fall through to the explanation below
  }
  usage(2, "no key: set INFERENCE_COOP_API_KEY or run 'micropibox --store-key'");
}

// --- compare ---------------------------------------------------------------
const servedSet = new Set(served);
const missing = served.filter((id) => !seen.has(id) && !NOT_PINNABLE.has(id));
const stale = pinned.filter((id) => !servedSet.has(id));
const skipped = served.filter((id) => NOT_PINNABLE.has(id)).length;
// A documented id this file deliberately cannot pin, listed but no longer
// served, is worth a warning: NOT_PINNABLE is aging.
const skippedGone = [...NOT_PINNABLE].filter((id) => !servedSet.has(id));

if (missing.length) {
  problems.push(
    `the gateway serves these ids but ${modelsPath} does not pin them: ${missing.join(", ")}`,
  );
}
if (stale.length) {
  problems.push(`pinned but no longer served: ${stale.join(", ")}`);
}
if (skippedGone.length) {
  problems.push(`listed as unpinnable but no longer served: ${skippedGone.join(", ")}`);
}

if (asJson) {
  process.stdout.write(
    `${JSON.stringify({ models: modelsPath, pinned: pinned.length, served: served.length, missing, stale, problems }, null, 2)}\n`,
  );
} else if (problems.length === 0) {
  process.stdout.write(
    `inference.coop: ${pinned.length} pinned models match the gateway (${served.length} served, ${skipped} unpinnable)\n`,
  );
} else {
  process.stdout.write(`inference.coop: ${pinned.length} pinned, ${served.length} served\n`);
  for (const problem of problems) process.stdout.write(`  - ${problem}\n`);
}
process.exit(problems.length === 0 ? 0 : 1);

function fail(messages) {
  for (const message of messages) process.stderr.write(`check-inference-coop-models: ${message}\n`);
  process.exit(1);
}

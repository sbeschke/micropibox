#!/usr/bin/env node
// Generate the provider presets in guest/providers/ from pi's own provider
// registry, so `micropibox --provider <name>` can select every provider pi
// supports with the same id, API-key variable and endpoint pi uses.
//
// Run it on a machine that has pi installed, with the pi-coding-agent package
// as the working directory (so "@earendil-works/pi-ai" resolves), or point
// PI_AI_MODULE at the package's providers/all.js:
//
//   cd "$(npm root -g)/@earendil-works/pi-coding-agent"
//   node ~/src/micropibox/tools/gen-provider-presets.mjs
//
// The script only writes provider.conf files. A preset without models.json
// deliberately lets pi use its built-in model catalog for that provider, which
// stays current with pi; add guest/providers/<name>/models.json by hand to pin
// or extend the model list.
//
// Each provider falls into one of three kinds, mirroring how pi authenticates
// it:
//
//   key     a single API key. micropibox keeps it in the host keyring and the
//           guest only ever holds a microsandbox placeholder.
//   oauth   a browser/device login: nothing to store on the host, so the guest
//           is configured with the provider id and the key check is skipped;
//           run `/login <provider>` inside the sandbox.
//   manual  pi needs more than one host value (account id, base URL, cloud
//           credentials, an app-provided Google client). micropibox cannot
//           supply those yet, so the preset is listed with what it needs and
//           refused with an explanation instead of producing a broken sandbox.
//
// The overlay below records, per pi provider id, what the registry does not
// expose: the primary API-key variable, the auth kind, the header the key must
// reach the provider in, and whether/where a key check can probe.
import { readFileSync, readdirSync, writeFileSync, existsSync, mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolve(HERE, "..");
const PROVIDERS_DIR = join(REPO_ROOT, "guest", "providers");
const MODULE = process.env.PI_AI_MODULE ?? "@earendil-works/pi-ai/providers/all";

// Primary API-key variable per provider id (from pi's docs/providers.md and the
// registry). `env` must appear in the provider's own env-var list; the script
// fails otherwise, which is the signal to revisit this overlay after a pi
// update.
//
// kind:     "key" | "oauth" | "manual"                    (default "key")
// check:    "bearer" | "x-api-key" | "google" | "none"    (default "bearer")
// checkUrl: probe URL when `<baseUrl>/models` is not it
// headers:  header fields microsandbox substitutes the key into
//           (default: ["authorization"])
// keyService: keyring service when two provider ids share one key
// requires: what pi needs beyond a single host value   (kind "manual")
// note:     one line shown when the preset is selected (kind "manual")
const OVERLAY = {
  "amazon-bedrock": {
    env: "AWS_BEARER_TOKEN_BEDROCK",
    kind: "manual",
    requires: "AWS credentials (profile, IAM keys, or a role) plus AWS_REGION",
    note: "Bedrock uses the AWS credential chain, which micropibox cannot pass into the sandbox yet",
  },
  "ant-ling": { env: "ANT_LING_API_KEY" },
  anthropic: {
    env: "ANTHROPIC_API_KEY",
    check: "x-api-key",
    checkUrl: "https://api.anthropic.com/v1/models",
    headers: ["authorization", "x-api-key"],
  },
  azure: {
    env: "AZURE_OPENAI_API_KEY",
    kind: "manual",
    requires: "AZURE_OPENAI_API_KEY plus AZURE_OPENAI_BASE_URL (or AZURE_OPENAI_RESOURCE_NAME)",
    note: "the Azure endpoint is per deployment, so it has to be part of the sandbox definition",
  },
  baseten: { env: "BASETEN_API_KEY" },
  cerebras: { env: "CEREBRAS_API_KEY" },
  "cloudflare-ai-gateway": {
    env: "CLOUDFLARE_API_KEY",
    kind: "manual",
    requires: "CLOUDFLARE_API_KEY plus CLOUDFLARE_ACCOUNT_ID and CLOUDFLARE_GATEWAY_ID",
    note: "the gateway URL is built from the account and gateway ids",
  },
  "cloudflare-workers-ai": {
    env: "CLOUDFLARE_API_KEY",
    kind: "manual",
    requires: "CLOUDFLARE_API_KEY plus CLOUDFLARE_ACCOUNT_ID",
    note: "the endpoint URL is built from the account id",
  },
  deepseek: { env: "DEEPSEEK_API_KEY", checkUrl: "https://api.deepseek.com/v1/models" },
  fireworks: { env: "FIREWORKS_API_KEY", checkUrl: "https://api.fireworks.ai/inference/v1/models" },
  "github-copilot": {
    env: "COPILOT_GITHUB_TOKEN",
    check: "none",
    note: "pi exchanges the GitHub token for a Copilot token, so there is no endpoint to probe with the raw key",
  },
  google: {
    env: "GEMINI_API_KEY",
    check: "google",
    checkUrl: "https://generativelanguage.googleapis.com/v1beta/models",
    headers: ["x-goog-api-key"],
  },
  "google-vertex": {
    env: "GOOGLE_CLOUD_API_KEY",
    kind: "manual",
    requires: "GOOGLE_CLOUD_API_KEY, or ADC plus GOOGLE_CLOUD_PROJECT and GOOGLE_CLOUD_LOCATION",
    note: "the project and location are per deployment and cannot be derived from a key",
  },
  "google-ai-ultra": {
    env: "GOOGLE_AI_ULTRA",
    kind: "manual",
    requires: "a browser login in pi itself",
    note: "this plan authenticates through pi's own Google client, not a key",
  },
  groq: { env: "GROQ_API_KEY" },
  huggingface: { env: "HF_TOKEN", checkUrl: "https://router.huggingface.co/v1/models" },
  "kimi-coding": { env: "KIMI_API_KEY" },
  meta: { env: "META_API_KEY" },
  minimax: {
    env: "MINIMAX_API_KEY",
    check: "none",
    note: "the Anthropic-compatible endpoint has no documented key-check route",
  },
  "minimax-cn": {
    env: "MINIMAX_CN_API_KEY",
    check: "none",
    note: "the Anthropic-compatible endpoint has no documented key-check route",
  },
  mistral: { env: "MISTRAL_API_KEY", checkUrl: "https://api.mistral.ai/v1/models" },
  moonshotai: { env: "MOONSHOT_API_KEY" },
  "moonshotai-cn": { env: "MOONSHOT_API_KEY", keyService: "moonshotai" },
  nvidia: { env: "NVIDIA_API_KEY" },
  openai: { env: "OPENAI_API_KEY" },
  "openai-codex": { env: "OPENAI_API_KEY", kind: "oauth" },
  opencode: {
    env: "OPENCODE_API_KEY",
    baseUrl: "https://opencode.ai/inference/openai/v1",
  },
  "opencode-go": {
    env: "OPENCODE_API_KEY",
    baseUrl: "https://opencode.ai/inference/go/openai/v1",
    keyService: "opencode",
  },
  openrouter: { env: "OPENROUTER_API_KEY" },
  "qwen-token-plan": { env: "QWEN_TOKEN_PLAN_TEAM_API_KEY" },
  "qwen-token-plan-cn": { env: "QWEN_TOKEN_PLAN_TEAM_CN_API_KEY" },
  "qwen-token-plan-individual": { env: "QWEN_TOKEN_PLAN_INDIVIDUAL_API_KEY" },
  "qwen-token-plan-individual-cn": { env: "QWEN_TOKEN_PLAN_INDIVIDUAL_CN_API_KEY" },
  radius: { env: "RADIUS_API_KEY", baseUrl: "https://radius.pi.dev/v1" },
  together: { env: "TOGETHER_API_KEY" },
  typesafe: {
    env: "TYPESAFE_API_KEY",
    kind: "manual",
    requires: "decision models declared in models.json",
    note: "TypeSafe serves pi's decision models, not chat models; add it through models.json",
  },
  "vercel-ai-gateway": { env: "AI_GATEWAY_API_KEY", checkUrl: "https://ai-gateway.vercel.sh/v1/models" },
  xai: { env: "XAI_API_KEY" },
  xiaomi: { env: "XIAOMI_API_KEY" },
  "xiaomi-token-plan-ams": { env: "XIAOMI_TOKEN_PLAN_AMS_API_KEY" },
  "xiaomi-token-plan-cn": { env: "XIAOMI_TOKEN_PLAN_CN_API_KEY" },
  "xiaomi-token-plan-sgp": { env: "XIAOMI_TOKEN_PLAN_SGP_API_KEY" },
  zai: { env: "ZAI_API_KEY" },
  "zai-coding-cn": { env: "ZAI_CODING_CN_API_KEY" },
};

const moduleUrl = resolveModule(MODULE);
const pi = await import(moduleUrl);
const providers = [...pi.builtinProviders(), pi.googleAiUltraProvider({})];
const piVersion = readVersion(moduleUrl);

const seen = new Set();
const generated = [];
for (const provider of providers) {
  const meta = OVERLAY[provider.id];
  if (!meta) {
    fail(`no overlay entry for pi provider "${provider.id}"; add one to tools/gen-provider-presets.mjs`);
  }
  seen.add(provider.id);
  generated.push(await renderPreset(provider, meta));
}
for (const id of Object.keys(OVERLAY)) {
  if (!seen.has(id)) fail(`overlay entry "${id}" is not a provider in @earendil-works/pi-ai ${piVersion}`);
}

mkdirSync(PROVIDERS_DIR, { recursive: true });
for (const { id, name, body } of generated) {
  const dir = join(PROVIDERS_DIR, id);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "provider.conf"), body);
  console.log(`wrote ${rel(join(dir, "provider.conf"))}`);
}
warnAboutStalePresets(seen);
console.log(`${generated.length} presets generated from @earendil-works/pi-ai ${piVersion}`);

async function renderPreset(provider, meta) {
  const kind = meta.kind ?? "key";
  const name = provider.name;
  const baseUrl = meta.baseUrl ?? provider.baseUrl;
  const apiKeyEnv = provider.auth?.apiKey ? await captureEnv(provider) : [];
  if (meta.env && apiKeyEnv.length > 0 && !apiKeyEnv.includes(meta.env)) {
    fail(`overlay env ${meta.env} for "${provider.id}" is not in the provider's env list (${apiKeyEnv.join(", ")})`);
  }
  if (kind === "key" && !meta.env) fail(`provider "${provider.id}" is a key provider without an env variable`);
  if (kind === "key" && !baseUrl) fail(`provider "${provider.id}" is a key provider without a base URL`);

  const checkUrl = meta.checkUrl ?? (baseUrl && kind === "key" ? `${trimSlash(baseUrl)}/models` : undefined);
  const headers = meta.headers ?? ["authorization"];
  const host = baseUrl ? new URL(baseUrl).host : undefined;
  const lines = [];
  lines.push(`# Provider preset: ${name} (pi provider id "${provider.id}").`);
  lines.push("#");
  lines.push(`# Generated by tools/gen-provider-presets.mjs from @earendil-works/pi-ai ${piVersion};`);
  lines.push("# edit the generator, not this file. bin/micropibox sources it on the host.");
  describeKind(lines, kind, provider.id, meta);
  lines.push("PROVIDER_PRESET=1");
  lines.push(`PROVIDER_LABEL=${quote(name)}`);
  lines.push(`PROVIDER_AUTH_ID=${quote(provider.id)}`);
  if (kind === "manual") {
    lines.push('PROVIDER_AUTH_KIND="manual"');
    lines.push(`PROVIDER_REQUIRES=${quote(meta.requires ?? "")}`);
    lines.push(`PROVIDER_NOTE=${quote(meta.note ?? "")}`);
    if (baseUrl) lines.push(`PROVIDER_BASE_URL=${quote(baseUrl)}`);
    return { id: provider.id, name, body: lines.join("\n") + "\n" };
  }
  if (kind === "oauth") {
    lines.push('PROVIDER_AUTH_KIND="oauth"');
    lines.push(`PROVIDER_BASE_URL=${quote(baseUrl)}`);
    return { id: provider.id, name, body: lines.join("\n") + "\n" };
  }
  const check = meta.check ?? "bearer";
  lines.push(`PROVIDER_BASE_URL=${quote(baseUrl)}`);
  lines.push(`PROVIDER_CHECK_URL=${quote(checkUrl)}`);
  if (check !== "bearer") lines.push(`PROVIDER_CHECK_MODE=${quote(check)}`);
  lines.push(`PROVIDER_SECRET_NAME=${quote(meta.env)}`);
  lines.push(`PROVIDER_GATEWAY_HOST=${quote(host)}`);
  if (meta.keyService) lines.push(`PROVIDER_KEY_SERVICE=${quote(meta.keyService)}`);
  if (headers.join(" ") !== "authorization") {
    lines.push(`PROVIDER_SECRET_HEADERS=${quote(headers.join(" "))}`);
  }
  if (meta.note) lines.push(`PROVIDER_NOTE=${quote(meta.note)}`);
  return { id: provider.id, name, body: lines.join("\n") + "\n" };
}

function describeKind(lines, kind, id, meta) {
  if (kind === "oauth") {
    lines.push("#");
    lines.push("# pi authenticates this provider with a browser/device login, so there is no");
    lines.push("# host key: the sandbox holds no secret and `/login` inside pi stores the");
    lines.push("# credential in the guest, where it dies with the sandbox.");
    return;
  }
  if (kind === "manual") {
    lines.push("#");
    lines.push("# pi needs more than one host value for this provider, which micropibox cannot");
    lines.push("# pass in yet: the preset is listed (so `--list-providers` mirrors pi) and");
    lines.push("# refused with this explanation instead of producing a broken sandbox.");
    lines.push("#");
    lines.push(`# needs: ${meta.requires ?? "?"}`);
    return;
  }
  lines.push("#");
  lines.push("# kind \"key\": the API key lives in the host keyring and reaches the guest only");
  lines.push("# as a microsandbox placeholder, substituted into the header fields below for");
  lines.push("# the provider host. pi supplies the models and endpoint itself (this preset has");
  lines.push("# no models.json); add one to pin or extend the list.");
}

async function captureEnv(provider) {
  const names = [];
  const signal = new AbortController().signal;
  try {
    // With no credential and no env values this walks the provider's own env
    // list; some resolvers also probe files, which throws here and is harmless.
    await provider.auth.apiKey.resolve({
      ctx: { env: async (name) => void names.push(name) },
      credential: undefined,
      signal,
    });
  } catch {
    // the names collected so far are still the ones to compare against
  }
  return names;
}

// Resolve "<package>/<subpath>" from the current directory (or an explicit file
// path). ESM-only packages export no "require" condition, so require.resolve()
// cannot do this.
function resolveModule(specifier) {
  if (specifier.startsWith(".") || specifier.startsWith("/")) {
    return pathToFileURL(resolve(specifier)).href;
  }
  const slash = specifier.startsWith("@") ? specifier.indexOf("/", specifier.indexOf("/") + 1) : specifier.indexOf("/");
  if (slash < 0) fail(`PI_AI_MODULE must name a file in the package, e.g. "${specifier}/providers/all"`);
  const packageName = specifier.slice(0, slash);
  const subpath = specifier.slice(slash + 1);
  for (let dir = process.cwd(); ; dir = dirname(dir)) {
    const packageDir = join(dir, "node_modules", packageName);
    if (existsSync(join(packageDir, "package.json"))) {
      const pkg = JSON.parse(readFileSync(join(packageDir, "package.json"), "utf8"));
      const entry = exportEntry(pkg.exports, subpath);
      const target = typeof entry === "string" ? entry : entry?.import ?? entry?.default;
      if (!target) fail(`${packageName} does not export "./${subpath}"; set PI_AI_MODULE to a file path`);
      return pathToFileURL(join(packageDir, target)).href;
    }
    if (dirname(dir) === dir) break;
  }
  fail(`cannot find ${packageName} from ${process.cwd()}; run this inside the pi-coding-agent package directory or set PI_AI_MODULE`);
}

// Resolve an exports subpath, including the "./prefix/*" wildcard form.
function exportEntry(exports, subpath) {
  if (!exports) return undefined;
  const exact = exports[`./${subpath}`];
  if (exact !== undefined) return exact;
  for (const [key, entry] of Object.entries(exports)) {
    const star = key.indexOf("*");
    if (star < 0) continue;
    const prefix = key.slice(0, star);
    const suffix = key.slice(star + 1);
    if (subpath.startsWith(prefix.slice(2)) && subpath.endsWith(suffix)) {
      const wildcard = subpath.slice(prefix.length - 2, subpath.length - suffix.length);
      const expand = (value) => (typeof value === "string" ? value.replace("*", wildcard) : value);
      if (typeof entry === "string") return expand(entry);
      return { ...entry, import: expand(entry.import), default: expand(entry.default) };
    }
  }
  return undefined;
}

function readVersion(moduleUrl) {
  const candidates = ["../../package.json", "../../../package.json"];
  for (const candidate of candidates) {
    const url = new URL(candidate, moduleUrl);
    try {
      return JSON.parse(readFileSync(url, "utf8")).version;
    } catch {
      // try the next layout
    }
  }
  return "unknown";
}

function warnAboutStalePresets(seen) {
  for (const entry of readdirSync(PROVIDERS_DIR, { withFileTypes: true })) {
    if (!entry.isDirectory() || seen.has(entry.name)) continue;
    const conf = join(PROVIDERS_DIR, entry.name, "provider.conf");
    if (!existsSync(conf)) continue;
    if (!readFileSync(conf, "utf8").includes("PROVIDER_PRESET=1")) continue;
    console.warn(`warning: ${rel(conf)} is a preset for a provider pi no longer lists; review and remove it`);
  }
}

function quote(value) {
  if (typeof value !== "string" || value.length === 0) fail(`cannot quote ${JSON.stringify(value)}`);
  if (/[\n\r\t]/.test(value)) fail(`value contains control characters: ${JSON.stringify(value)}`);
  return `"${value.replace(/["\\$`]/g, (c) => `\\${c}`)}"`;
}

function trimSlash(url) {
  return url.replace(/\/+$/u, "");
}

function rel(path) {
  return path.startsWith(REPO_ROOT + "/") ? path.slice(REPO_ROOT.length + 1) : path;
}

function fail(message) {
  console.error(`gen-provider-presets: ${message}`);
  process.exit(1);
}

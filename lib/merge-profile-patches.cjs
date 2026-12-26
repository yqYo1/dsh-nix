// Only needed when both the declaration and the local patch changed. Retain
// YAML nodes, not JS objects: a literal string and a !!js expression with
// identical text are different settings. Never execute expressions.
const fs = require("node:fs");
const { isDeepStrictEqual: equal } = require("node:util");
const jsTag = "tag:yaml.org,2002:js";
const yaml = require("yaml");

function check(condition) {
  if (!condition) throw new Error("ambiguous patch");
}

// Compare content, tags and comments independently of offsets and quoting.
// Cross-row anchors and aliases cannot safely move between files.
function signature(node) {
  if (!node) return null;
  check(!node.anchor && !yaml.isAlias(node));
  check(!node.tag || (yaml.isScalar(node) && node.tag === jsTag));
  const comments = [node.commentBefore, node.comment];
  if (yaml.isPair(node)) {
    check(typeof node.key?.value === "string" && !node.key.tag);
    return [comments, signature(node.key), signature(node.value)];
  }
  if (yaml.isScalar(node)) {
    if (typeof node.value === "number") {
      check(
        Number.isFinite(node.value) &&
          (!Number.isInteger(node.value) || Number.isSafeInteger(node.value)),
      );
    }
    return [comments, "scalar", node.tag, node.value];
  }
  return [
    comments,
    yaml.isMap(node) ? "map" : "seq",
    node.items.map(signature),
  ];
}

function parse(text) {
  const doc = yaml.parseDocument(text, {
    schema: "core",
    customTags: [{ tag: jsTag, resolve: (source) => source }],
    logLevel: "error",
  });
  // parseDocument reports extra documents as errors (MULTIPLE_DOCS).
  check(!doc.errors.length && !doc.warnings.length && yaml.isSeq(doc.contents));
  check(!doc.contents.anchor && !doc.contents.tag);
  const rows = new Map();
  let inserts = 0;
  for (const node of doc.contents.items) {
    check(yaml.isMap(node));
    // An insert has no independent override ID. Keep unchanged insertions in
    // place, but never guess how changed insertions retarget other rows.
    const id = node.has("insert") ? inserts++ : node.get("id");
    if (!node.has("insert")) {
      check(typeof id === "string" && id.length && !node.get("id", true).tag);
      check(!node.has("group") && !yaml.isSeq(node.get("config", true)));
    }
    check(!rows.has(id));
    rows.set(id, { node, value: signature(node) });
  }
  return { doc, rows };
}

function choose(base, user, next) {
  if (equal(user, base)) return next;
  check(equal(base, next) || equal(user, next));
  return user;
}

function merge(base, local, next) {
  const { doc } = local;
  const merged = new Map();
  for (const id of new Set([
    ...next.rows.keys(),
    ...local.rows.keys(),
    ...base.rows.keys(),
  ])) {
    const old = base.rows.get(id)?.value;
    const user = local.rows.get(id);
    const declared = next.rows.get(id);
    if (typeof id === "number")
      check(equal(old, user?.value) && equal(old, declared?.value));
    const selected = choose(old, user?.value, declared?.value);
    if (selected)
      merged.set(id, selected === user?.value ? user.node : declared.node);
  }
  // Honor declaration order without silently reordering the user's rows.
  check(
    equal(
      [...local.rows.keys()].filter((id) => merged.has(id)),
      [...merged.keys()].filter((id) => local.rows.has(id)),
    ),
  );
  for (const field of ["commentBefore", "comment"]) {
    doc[field] = choose(base.doc[field], doc[field], next.doc[field]);
    doc.contents[field] = choose(
      base.doc.contents[field],
      doc.contents[field],
      next.doc.contents[field],
    );
  }
  doc.contents.flow = false;
  doc.contents.items = [...merged.values()];
  const text = doc.toString({ lineWidth: 0 });
  check(equal(signature(parse(text).doc.contents), signature(doc.contents)));
  return text;
}

try {
  const files = process.argv.slice(2);
  check(files.length === 3);
  const utf8 = new TextDecoder("utf-8", { fatal: true });
  process.stdout.write(
    merge(...files.map((file) => parse(utf8.decode(fs.readFileSync(file))))),
  );
} catch {
  // The parser's errors can contain secrets from the local patch.
  console.error(
    "programs.dsh: conflicting or unsupported profile patch edits; reconcile cordis.patch.yml before switching",
  );
  process.exitCode = 1;
}

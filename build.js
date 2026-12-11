const fs = require("node:fs");
const path = require("node:path");

const root = __dirname;
const outputDirectory = path.join(root, "dist");
const variableNames = [
  "NEXT_PUBLIC_SUPABASE_URL",
  "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"
];

function loadLocalEnvironmentFile() {
  const environmentPath = path.join(root, ".env.local");
  if (!fs.existsSync(environmentPath)) return;

  for (const line of fs.readFileSync(environmentPath, "utf8").split(/\r?\n/)) {
    const match = /^\s*(NEXT_PUBLIC_SUPABASE_URL|NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY)\s*=\s*(.*?)\s*$/.exec(line);
    if (!match || process.env[match[1]]) continue;

    let value = match[2];
    if (value.length >= 2 &&
      ((value.startsWith('"') && value.endsWith('"')) ||
       (value.startsWith("'") && value.endsWith("'")))) {
      value = value.slice(1, -1);
    }
    process.env[match[1]] = value;
  }
}

loadLocalEnvironmentFile();

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
if (!supabaseUrl || !publishableKey) {
  throw new Error(
    "Set NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY before building."
  );
}

fs.mkdirSync(outputDirectory, { recursive: true });
for (const fileName of ["index.html", "style.css", "app.js"]) {
  fs.copyFileSync(path.join(root, fileName), path.join(outputDirectory, fileName));
}

const config = {
  url: supabaseUrl,
  anonKey: publishableKey
};
fs.writeFileSync(
  path.join(outputDirectory, "supabase-config.js"),
  `window.SUPABASE_CONFIG = ${JSON.stringify(config)};\n`,
  "utf8"
);
console.log("Built the static site in dist/.");

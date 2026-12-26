import { readdir, readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { resolve } from "node:path";

import { PGlite } from "@electric-sql/pglite";
import { pgtap } from "@electric-sql/pglite-pgtap";
import { postgis } from "@electric-sql/pglite-postgis";

const directory = fileURLToPath(new URL(".", import.meta.url));
const migrationDirectory = resolve(directory, "../migrations");
const migrationPaths = (await readdir(migrationDirectory))
  .filter((name) => name.endsWith(".sql"))
  .sort()
  .map((name) => resolve(migrationDirectory, name));
const testPath = resolve(directory, "schema.test.sql");
const migration = (
  await Promise.all(migrationPaths.map((path) => readFile(path, "utf8")))
).join("\n");
const tests = await readFile(testPath, "utf8");

const database = new PGlite({
  extensions: { pgtap, postgis },
});

try {
  await database.exec(`
    create role anon;
    create role authenticated;
    create role service_role;
    create schema auth;
    create table auth.users (id uuid primary key);
    create function auth.uid()
    returns uuid
    language sql
    stable
    as $$
      select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    create function auth.jwt()
    returns jsonb
    language sql
    stable
    as $$
      select coalesce(
        nullif(current_setting('request.jwt.claims', true), '')::jsonb,
        '{}'::jsonb
      )
    $$;
  `);
  await database.exec("create extension if not exists pgtap");
  const migrationResults = await database.exec(migration);
  const testResults = await database.exec(tests);

  const output = [...migrationResults, ...testResults]
    .flatMap((result) => result.rows ?? [])
    .map((row) => Object.values(row).join(" "))
    .filter(Boolean);
  const failures = output.filter((line) => line.startsWith("not ok"));
  if (failures.length > 0) {
    throw new Error(output.join("\n"));
  }

  console.log(output.join("\n"));
  console.log("PASS Supabase schema pgTAP checks with PostGIS-enabled PostgreSQL");
} finally {
  await database.close();
}

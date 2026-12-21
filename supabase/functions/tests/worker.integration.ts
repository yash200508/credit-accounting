// Opt-in smoke test on loopback only. Run with a disposable, seeded PostgreSQL database.
import postgres from "postgres";
import { queueOn } from "../_shared/queue.ts";
const port = Number(Deno.env.get("BUNK_TEST_PG_PORT"));
const password = Deno.env.get("BUNK_TEST_PG_PASSWORD");
if (!Number.isSafeInteger(port) || port < 1 || port > 65535 || !password) {
  throw Error("Missing local database config");
}
const connection = postgres({
  host: "127.0.0.1",
  port,
  username: "postgres",
  database: "postgres",
  password,
  max: 1,
  prepare: false,
  connect_timeout: 4,
});
try {
  await connection.unsafe("begin");
  const [check] =
    await connection`select to_regprocedure('app_private.notification_worker(text,jsonb)') is not null as installed`;
  if (!check.installed) {
    const file = new URL(
      "../../migrations/20261218224619_bunk_notifications.sql",
      import.meta.url,
    );
    await connection.unsafe(await Deno.readTextFile(file));
  }
  // Give the test session membership at role creation. The disposable role
  // cannot log in and the role and grants are rolled back with the test.
  await connection.unsafe("create role bunk_notification_smoke nologin role postgres");
  await connection.unsafe("grant usage on schema app_private to bunk_notification_smoke");
  await connection.unsafe(
    "grant execute on function app_private.notification_worker(text,jsonb) to bunk_notification_smoke",
  );
  await connection.unsafe("set local role bunk_notification_smoke");
  const [access] =
    await connection`select current_user as actor, has_table_privilege(current_user,'app_private.notification_outbox','select') as direct`;
  if (access.actor !== "bunk_notification_smoke" || access.direct) {
    throw Error("Worker must only use the queue function");
  }
  const work = queueOn(connection);
  const event = crypto.randomUUID();
  if (
    await work("otp_claim", { event }) !== "claimed" ||
    await work("otp_finish", { event, status: "sent" }) !== "sent" ||
    await work("otp_claim", { event }) !== "sent"
  ) throw Error("DB round trip failed");
  console.log("Verified restricted worker and OTP idempotency over loopback.");
} catch (error) {
  // Preserve the database error even if shutdown also fails on the runner.
  console.error("Restricted worker check failed", error instanceof Error ? error.message : "unknown error");
  throw error;
} finally {
  try {
    await connection.unsafe("rollback");
  } finally {
    // The client can unref its last socket before Deno resolves top-level await.
    // All statements, including the rollback, have already been awaited.
    await connection.end({ timeout: 1 });
  }
}

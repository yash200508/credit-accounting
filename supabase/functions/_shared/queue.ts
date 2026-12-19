import postgres from "postgres";

export type Work = (
  op: string,
  payload: Record<string, string | string[]>,
) => Promise<unknown>;

let db: ReturnType<typeof postgres> | undefined;

export function queueOn(connection: ReturnType<typeof postgres>): Work {
  return async (op, payload) => {
    const [row] =
      await connection`select app_private.notification_worker(${op},${
        connection.json(payload)
      }::jsonb) as response`;
    return row.response;
  };
}

// A dedicated login can only call this function. Do not use the default postgres administrator URL.
export const worker: Work = async (op, payload) => {
  const uri = Deno.env.get("BUNK_NOTIFICATION_DATABASE_URL");
  if (
    !uri ||
    ["postgres", "supabase_admin"].includes(new URL(uri).username.split(".")[0])
  ) {
    throw Error("Notification worker login required");
  }
  db ??= postgres(uri, {
    prepare: false,
    max: 1,
    ssl: "verify-full",
    connect_timeout: 3,
    idle_timeout: 15,
    onnotice: () => {},
  });
  return await queueOn(db)(op, payload);
};

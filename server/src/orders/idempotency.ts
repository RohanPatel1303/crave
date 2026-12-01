import { createHash } from "node:crypto";

/** A stored answer to a request, kept so a repeat gets the same answer. */
export type IdempotencyRecord = {
  /** SHA-256 of the canonical request body, from {@link hashBody}. */
  bodyHash: string;
  status: number;
  body: unknown;
};

export type IdempotencyStore = {
  /** Returns the record for this user's key, or undefined if missing or expired. */
  lookup(userId: string, key: string): IdempotencyRecord | undefined;
  save(userId: string, key: string, record: IdempotencyRecord): void;
};

type Entry = { record: IdempotencyRecord; savedAtMs: number };

/**
 * Keeps idempotency records in memory for `ttlMs`, scoped to each user.
 *
 * Records are lost when the process restarts and are not shared between
 * processes.
 */
export function createIdempotencyStore({
  now,
  ttlMs,
}: {
  now: () => Date;
  ttlMs: number;
}): IdempotencyStore {
  // Every record lives for the same ttlMs, so insertion order is also expiry
  // order, and expired records can be dropped from the front.
  const entries = new Map<string, Entry>();

  const storageKey = (userId: string, key: string) =>
    JSON.stringify([userId, key]);
  const isExpired = (entry: Entry, nowMs: number) =>
    nowMs - entry.savedAtMs >= ttlMs;

  function pruneExpired(nowMs: number): void {
    for (const [id, entry] of entries) {
      if (!isExpired(entry, nowMs)) return;
      entries.delete(id);
    }
  }

  return {
    lookup(userId, key) {
      const id = storageKey(userId, key);
      const entry = entries.get(id);
      if (entry === undefined) return undefined;
      if (isExpired(entry, now().getTime())) {
        entries.delete(id);
        return undefined;
      }
      return entry.record;
    },

    save(userId, key, record) {
      const nowMs = now().getTime();
      pruneExpired(nowMs);
      const id = storageKey(userId, key);
      // Re-inserting moves the key to the back, keeping insertion order.
      entries.delete(id);
      entries.set(id, { record, savedAtMs: nowMs });
    },
  };
}

/**
 * Returns the SHA-256 hex digest of `value` as canonical JSON: object keys
 * sorted at every level, array order kept.
 */
export function hashBody(value: unknown): string {
  return createHash("sha256").update(canonicalJson(value)).digest("hex");
}

function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) {
    return `[${value.map(canonicalJson).join(",")}]`;
  }
  if (typeof value === "object" && value !== null) {
    const fields = Object.entries(value)
      .filter(([, v]) => v !== undefined)
      // Object keys are unique, so no two are equal.
      .sort(([a], [b]) => (a < b ? -1 : 1))
      .map(([k, v]) => `${JSON.stringify(k)}:${canonicalJson(v)}`);
    return `{${fields.join(",")}}`;
  }
  // JSON.stringify(undefined) is undefined, not a string; JSON has null.
  if (value === undefined) return "null";
  return JSON.stringify(value);
}

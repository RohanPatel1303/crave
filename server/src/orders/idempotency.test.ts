import { beforeEach, describe, expect, it } from "vitest";
import {
  createIdempotencyStore,
  hashBody,
  type IdempotencyRecord,
  type IdempotencyStore,
} from "./idempotency.js";

const hour = 60 * 60 * 1000;
const record: IdempotencyRecord = {
  bodyHash: "abc",
  status: 201,
  body: { id: "ord_1" },
};

describe("createIdempotencyStore", () => {
  let nowMs: number;
  let store: IdempotencyStore;

  beforeEach(() => {
    nowMs = Date.UTC(2026, 10, 30, 12);
    store = createIdempotencyStore({
      now: () => new Date(nowMs),
      ttlMs: 48 * hour,
    });
  });

  it("returns undefined for a key never saved", () => {
    expect(store.lookup("alice", "k1")).toBeUndefined();
  });

  it("returns a saved record", () => {
    store.save("alice", "k1", record);

    expect(store.lookup("alice", "k1")).toEqual(record);
  });

  it("keeps each user's keys apart", () => {
    store.save("alice", "k1", record);

    expect(store.lookup("bob", "k1")).toBeUndefined();
  });

  it("does not confuse user and key boundaries", () => {
    store.save("a", "bc", record);

    expect(store.lookup("ab", "c")).toBeUndefined();
  });

  it("keeps a record until the TTL has passed, then treats it as missing", () => {
    store.save("alice", "k1", record);

    nowMs += 48 * hour - 1;
    expect(store.lookup("alice", "k1")).toEqual(record);

    nowMs += 1;
    expect(store.lookup("alice", "k1")).toBeUndefined();
  });

  it("can save a key again after it expired", () => {
    store.save("alice", "k1", record);
    nowMs += 49 * hour;
    expect(store.lookup("alice", "k1")).toBeUndefined();

    const second = { ...record, body: { id: "ord_2" } };
    store.save("alice", "k1", second);

    expect(store.lookup("alice", "k1")).toEqual(second);
  });

  it("drops expired records when saving, and keeps live ones", () => {
    const start = nowMs;
    store.save("alice", "old", record);
    nowMs += 24 * hour;
    store.save("alice", "recent", record);
    nowMs += 25 * hour;
    store.save("alice", "new", record);

    // Turning the clock back shows which records are still held.
    nowMs = start;
    expect(store.lookup("alice", "old")).toBeUndefined();
    expect(store.lookup("alice", "recent")).toEqual(record);
  });
});

describe("hashBody", () => {
  it("is a SHA-256 hex digest", () => {
    expect(hashBody({ a: 1 })).toMatch(/^[0-9a-f]{64}$/);
  });

  it("ignores object key order at every level", () => {
    expect(hashBody({ a: 1, b: { c: 2, d: [{ e: 3, f: 4 }] } })).toBe(
      hashBody({ b: { d: [{ f: 4, e: 3 }], c: 2 }, a: 1 }),
    );
  });

  it("keeps array order", () => {
    expect(hashBody({ lines: [1, 2] })).not.toBe(hashBody({ lines: [2, 1] }));
  });

  it("differs when a value differs", () => {
    expect(hashBody({ quantity: 1 })).not.toBe(hashBody({ quantity: 2 }));
  });

  it("does not confuse a string with a number", () => {
    expect(hashBody({ quantity: 1 })).not.toBe(hashBody({ quantity: "1" }));
  });

  it("ignores undefined fields", () => {
    expect(hashBody({ a: 1, b: undefined })).toBe(hashBody({ a: 1 }));
  });
});

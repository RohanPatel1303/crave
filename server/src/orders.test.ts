import pino from "pino";
import request from "supertest";
import { beforeEach, describe, expect, it } from "vitest";
import { z } from "zod";
import { createApp } from "./app.js";
import { createCatalog } from "./catalog/catalog.js";
import { loadConfig } from "./config.js";
import { createIdempotencyStore } from "./orders/idempotency.js";
import type { TokenVerifier } from "./token-verifier.js";

const config = loadConfig({
  OIDC_ISSUER: "http://localhost:8081/realms/crave",
  OIDC_AUDIENCE: "crave-api",
});

// The bearer token is the user's ID, so tests can act as different users.
const tokenVerifier: TokenVerifier = (token) =>
  Promise.resolve({ id: token, email: `${token}@example.test` });

function item(id: string, name: string, minorUnits: number, available = true) {
  return {
    id,
    name,
    description: "Tasty",
    price: { minorUnits, currency: "USD" },
    available,
  };
}

const catalog = createCatalog({
  restaurants: [
    { id: "taqueria-sol", name: "Taqueria Sol", cuisine: "Mexican" },
  ],
  menus: [
    {
      restaurantId: "taqueria-sol",
      currency: "USD",
      categories: [
        {
          id: "tacos",
          name: "Tacos",
          items: [
            item("al-pastor", "Al pastor taco", 450),
            item("pollo", "Pollo taco", 425),
            item("horchata", "Horchata", 300, false),
          ],
        },
      ],
    },
  ],
});

const hour = 60 * 60 * 1000;
const messageOf = (body: unknown) =>
  z.object({ message: z.string() }).parse(body).message;
const key = "6f1c2a4e-9b7d-4e3a-8c51-2d0f7a9e4b13";
const twoTacos = {
  restaurantId: "taqueria-sol",
  lines: [{ itemId: "al-pastor", quantity: 2 }],
};

let nowMs: number;
let idsIssued: number;
let app: ReturnType<typeof createApp>;

beforeEach(() => {
  nowMs = Date.UTC(2026, 10, 30, 23, 15);
  idsIssued = 0;
  const now = () => new Date(nowMs);
  app = createApp({
    config,
    logger: pino({ level: "silent" }),
    tokenVerifier,
    catalog,
    idempotency: createIdempotencyStore({ now, ttlMs: 48 * hour }),
    now,
    newId: () => `ord_${String(++idsIssued)}`,
  });
});

function placeOrder(
  body: object,
  options: { user?: string; idempotencyKey?: string | undefined } = {},
) {
  const { user = "alice" } = options;
  const idempotencyKey =
    "idempotencyKey" in options ? options.idempotencyKey : key;
  const req = request(app)
    .post("/orders")
    .set("Authorization", `Bearer ${user}`);
  if (idempotencyKey !== undefined) req.set("Idempotency-Key", idempotencyKey);
  return req.send(body);
}

describe("POST /orders", () => {
  it("returns 201 with the order priced from the catalog", async () => {
    const response = await placeOrder({
      restaurantId: "taqueria-sol",
      lines: [
        {
          itemId: "al-pastor",
          quantity: 2,
          unitPrice: { minorUnits: 1, currency: "USD" },
        },
      ],
      total: { minorUnits: 2, currency: "USD" },
    });

    expect(response.status).toBe(201);
    expect(response.body).toEqual({
      id: "ord_1",
      restaurantId: "taqueria-sol",
      status: "confirmed",
      lines: [
        {
          itemId: "al-pastor",
          name: "Al pastor taco",
          quantity: 2,
          unitPrice: { minorUnits: 450, currency: "USD" },
        },
      ],
      total: { minorUnits: 900, currency: "USD" },
      createdAt: "2026-11-30T23:15:00.000Z",
    });
  });

  it("answers the same request twice with the same order, creating it once", async () => {
    const first = await placeOrder(twoTacos);
    nowMs += hour;
    const second = await placeOrder(twoTacos);

    expect(first.status).toBe(201);
    expect(second.status).toBe(201);
    expect(second.body).toEqual(first.body);
    expect(idsIssued).toBe(1);
  });

  it("treats the same body with its keys reordered as the same request", async () => {
    const first = await placeOrder(twoTacos);
    const second = await placeOrder({
      lines: [{ quantity: 2, itemId: "al-pastor" }],
      restaurantId: "taqueria-sol",
    });

    expect(second.body).toEqual(first.body);
    expect(idsIssued).toBe(1);
  });

  it("rejects the same key with a different body with 409", async () => {
    const first = await placeOrder(twoTacos);
    const second = await placeOrder({
      restaurantId: "taqueria-sol",
      lines: [{ itemId: "al-pastor", quantity: 3 }],
    });

    expect(second.status).toBe(409);
    expect(second.body).toMatchObject({ code: "CONFLICT" });
    expect(idsIssued).toBe(1);

    // The key still answers its first request.
    const third = await placeOrder(twoTacos);
    expect(third.body).toEqual(first.body);
  });

  it("treats the same key from a different user as a new order", async () => {
    const alice = await placeOrder(twoTacos, { user: "alice" });
    const bob = await placeOrder(twoTacos, { user: "bob" });

    expect(alice.body).toMatchObject({ id: "ord_1" });
    expect(bob.status).toBe(201);
    expect(bob.body).toMatchObject({ id: "ord_2" });
  });

  it("treats an expired key as a new order", async () => {
    await placeOrder(twoTacos);
    nowMs += 49 * hour;
    const again = await placeOrder(twoTacos);

    expect(again.status).toBe(201);
    expect(again.body).toMatchObject({
      id: "ord_2",
      createdAt: "2026-12-03T00:15:00.000Z",
    });
  });

  it("returns 400 without an Idempotency-Key", async () => {
    const response = await placeOrder(twoTacos, { idempotencyKey: undefined });

    expect(response.status).toBe(400);
    expect(response.body).toMatchObject({ code: "VALIDATION" });
    expect(idsIssued).toBe(0);
  });

  it("returns 400 for an Idempotency-Key that is not a UUID", async () => {
    const response = await placeOrder(twoTacos, { idempotencyKey: "order-1" });

    expect(response.status).toBe(400);
    expect(response.body).toMatchObject({ code: "VALIDATION" });
  });

  it("returns 401 without a token", async () => {
    const response = await request(app)
      .post("/orders")
      .set("Idempotency-Key", key)
      .send(twoTacos);

    expect(response.status).toBe(401);
    expect(response.body).toMatchObject({ code: "UNAUTHORIZED" });
  });

  it("does not save a 400, so the key can still place the order", async () => {
    const bad = await placeOrder({ restaurantId: "taqueria-sol", lines: [] });
    const good = await placeOrder(twoTacos);

    expect(bad.status).toBe(400);
    expect(good.status).toBe(201);
  });

  it("saves a 422 and replays it with the new request's ID", async () => {
    const unknownItem = {
      restaurantId: "taqueria-sol",
      lines: [{ itemId: "burrito", quantity: 1 }],
    };
    const first = await placeOrder(unknownItem);
    const second = await placeOrder(unknownItem).set("X-Request-Id", "retry-1");

    expect(first.status).toBe(422);
    expect(second.status).toBe(422);
    expect(second.body).toEqual({
      code: "VALIDATION",
      message: messageOf(first.body),
      requestId: "retry-1",
    });

    // The key is used up, so a corrected body is a different request.
    const corrected = await placeOrder(twoTacos);
    expect(corrected.status).toBe(409);
    expect(idsIssued).toBe(0);
  });

  it("saves a sold-out 409, so a retry gets the same answer", async () => {
    const horchata = {
      restaurantId: "taqueria-sol",
      lines: [{ itemId: "horchata", quantity: 1 }],
    };
    const first = await placeOrder(horchata);
    const second = await placeOrder(horchata);

    expect(first.status).toBe(409);
    expect(second.status).toBe(409);
    expect(second.body).toMatchObject({
      code: "CONFLICT",
      message: messageOf(first.body),
    });
  });
});

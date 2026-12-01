import { Router, type Response } from "express";
import { z } from "zod";
import type { Catalog } from "../catalog/catalog.js";
import { ApiError } from "../error.js";
import {
  hashBody,
  type IdempotencyRecord,
  type IdempotencyStore,
} from "../orders/idempotency.js";
import { OrderRequest, priceOrder } from "../orders/price-order.js";

type OrdersRouteOptions = {
  catalog: Catalog;
  idempotency: IdempotencyStore;
  now: () => Date;
  newId: () => string;
};

const IdempotencyKey = z.uuid();
const StoredError = z.object({ code: z.string(), message: z.string() });

// Rejections that would be the same on every retry, so they are saved and
// replayed like a success. A 400 is not saved: the body never parsed.
const savedRejections = new Set([409, 422]);

export function ordersRoute({
  catalog,
  idempotency,
  now,
  newId,
}: OrdersRouteOptions): Router {
  const router = Router();

  router.post("/orders", (req, res) => {
    // requireAuth runs before this route and sets req.user, as for /me.
    const user = req.user;
    if (user === undefined) {
      throw new ApiError(401, "UNAUTHORIZED", "invalid token");
    }

    const key = IdempotencyKey.safeParse(req.get("Idempotency-Key"));
    if (!key.success) {
      throw new ApiError(400, "VALIDATION", "Idempotency-Key must be a UUID");
    }
    const body = OrderRequest.safeParse(req.body);
    if (!body.success) {
      throw new ApiError(400, "VALIDATION", "Request validation failed");
    }
    const bodyHash = hashBody(body.data);

    // The client sends the same key on every attempt at one order, so a retry
    // after a lost response gets the first answer instead of placing a second
    // order. The same key with a different body is a client bug, so it is
    // rejected rather than replayed. Nothing between this lookup and the save
    // below awaits, so two requests with the same key cannot both miss.
    const previous = idempotency.lookup(user.id, key.data);
    if (previous !== undefined) {
      if (previous.bodyHash !== bodyHash) {
        throw new ApiError(
          409,
          "CONFLICT",
          "Idempotency-Key was already used with a different request",
        );
      }
      replay(previous, res);
      return;
    }

    let record: IdempotencyRecord;
    try {
      const priced = priceOrder(catalog, body.data);
      record = {
        bodyHash,
        status: 201,
        body: {
          id: newId(),
          restaurantId: priced.restaurantId,
          status: "confirmed",
          lines: priced.lines,
          total: priced.total,
          createdAt: now().toISOString(),
        },
      };
    } catch (error) {
      if (error instanceof ApiError && savedRejections.has(error.status)) {
        idempotency.save(user.id, key.data, {
          bodyHash,
          status: error.status,
          body: { code: error.code, message: error.message },
        });
      }
      throw error;
    }

    idempotency.save(user.id, key.data, record);
    res.status(record.status).json(record.body);
  });

  return router;
}

// A saved rejection is rethrown, so its envelope carries this request's ID.
function replay(record: IdempotencyRecord, res: Response): void {
  if (record.status >= 400) {
    const { code, message } = StoredError.parse(record.body);
    throw new ApiError(record.status, code, message);
  }
  res.status(record.status).json(record.body);
}

import { z } from "zod";
import type { Catalog } from "../catalog/catalog.js";
import { Id, type MenuItem, type Price } from "../catalog/schema.js";
import { ApiError } from "../error.js";

// Unknown fields, such as a price the client sent, are stripped: prices only
// ever come from the catalog.
export const OrderLineRequest = z.object({
  itemId: Id,
  quantity: z.number().int().min(1).max(99),
});

export const OrderRequest = z.object({
  restaurantId: Id,
  lines: z
    .array(OrderLineRequest)
    .min(1)
    .refine(
      (lines) => new Set(lines.map((l) => l.itemId)).size === lines.length,
      "Each item may appear in only one line",
    ),
});

export type OrderRequest = z.infer<typeof OrderRequest>;

export type PricedLine = {
  itemId: string;
  name: string;
  quantity: number;
  unitPrice: Price;
};

export type PricedOrder = {
  restaurantId: string;
  lines: PricedLine[];
  total: Price;
};

/**
 * Validates an order request and prices it from the catalog.
 *
 * Throws an {@link ApiError}: 400 VALIDATION for a malformed body, empty
 * lines, a quantity outside 1 to 99, or a repeated item; 422 VALIDATION for
 * an unknown restaurant or item; 409 CONFLICT for a sold-out item.
 */
export function priceOrder(catalog: Catalog, request: unknown): PricedOrder {
  const parsed = OrderRequest.safeParse(request);
  if (!parsed.success) {
    throw new ApiError(400, "VALIDATION", "Request validation failed");
  }
  const { restaurantId, lines } = parsed.data;

  const menu = catalog.menuFor(restaurantId);
  if (menu === undefined) {
    throw new ApiError(422, "VALIDATION", "Unknown restaurant");
  }

  const itemsById = new Map<string, MenuItem>();
  for (const category of menu.categories) {
    for (const item of category.items) itemsById.set(item.id, item);
  }

  // Every item must exist before availability is checked, so a request with
  // both problems is always a 422.
  const resolved = lines.map((line) => {
    const item = itemsById.get(line.itemId);
    if (item === undefined) {
      throw new ApiError(422, "VALIDATION", `Unknown item "${line.itemId}"`);
    }
    return { line, item };
  });

  const soldOut = resolved.find(({ item }) => !item.available);
  if (soldOut !== undefined) {
    throw new ApiError(
      409,
      "CONFLICT",
      `Item "${soldOut.item.id}" is sold out`,
    );
  }

  const priced = resolved.map(({ line, item }): PricedLine => ({
    itemId: item.id,
    name: item.name,
    quantity: line.quantity,
    unitPrice: { ...item.price },
  }));

  // Prices are integers in minor units, so this sum is exact.
  const totalMinorUnits = priced.reduce(
    (sum, line) => sum + line.unitPrice.minorUnits * line.quantity,
    0,
  );

  return {
    restaurantId,
    lines: priced,
    total: { minorUnits: totalMinorUnits, currency: menu.currency },
  };
}

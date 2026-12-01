import { describe, expect, it } from "vitest";
import { createCatalog } from "../catalog/catalog.js";
import { ApiError } from "../error.js";
import { priceOrder } from "./price-order.js";

function item(id: string, minorUnits: number, available = true) {
  return {
    id,
    name: `Item ${id}`,
    description: "Tasty",
    price: { minorUnits, currency: "USD" },
    available,
  };
}

const catalog = createCatalog({
  restaurants: [
    { id: "taqueria-sol", name: "Taqueria Sol", cuisine: "Mexican" },
    { id: "no-menu", name: "No Menu", cuisine: "Mystery" },
  ],
  menus: [
    {
      restaurantId: "taqueria-sol",
      currency: "USD",
      categories: [
        { id: "tacos", name: "Tacos", items: [item("al-pastor", 450)] },
        {
          id: "sides",
          name: "Sides",
          items: [
            item("elote", 333),
            item("salsa", 1),
            item("horchata", 199, false),
          ],
        },
      ],
    },
  ],
});

function order(lines: unknown[], restaurantId = "taqueria-sol") {
  return { restaurantId, lines };
}

function expectApiError(request: unknown, status: number, code: string) {
  let thrown: unknown;
  try {
    priceOrder(catalog, request);
  } catch (error) {
    thrown = error;
  }
  expect(thrown).toBeInstanceOf(ApiError);
  expect(thrown).toMatchObject({ status, code });
}

describe("priceOrder", () => {
  it("prices lines from the catalog and returns the order's shape", () => {
    expect(
      priceOrder(catalog, order([{ itemId: "al-pastor", quantity: 2 }])),
    ).toEqual({
      restaurantId: "taqueria-sol",
      lines: [
        {
          itemId: "al-pastor",
          name: "Item al-pastor",
          quantity: 2,
          unitPrice: { minorUnits: 450, currency: "USD" },
        },
      ],
      total: { minorUnits: 900, currency: "USD" },
    });
  });

  it("takes prices from the catalog even if the body has its own", () => {
    const priced = priceOrder(catalog, {
      restaurantId: "taqueria-sol",
      lines: [
        {
          itemId: "al-pastor",
          quantity: 1,
          name: "Free taco",
          unitPrice: { minorUnits: 1, currency: "USD" },
        },
      ],
      total: { minorUnits: 1, currency: "USD" },
    });

    expect(priced.lines).toEqual([
      {
        itemId: "al-pastor",
        name: "Item al-pastor",
        quantity: 1,
        unitPrice: { minorUnits: 450, currency: "USD" },
      },
    ]);
    expect(priced.total).toEqual({ minorUnits: 450, currency: "USD" });
    expect(priced).not.toHaveProperty("total.minorUnits", 1);
  });

  it("totals the exact sum in minor units", () => {
    const priced = priceOrder(
      catalog,
      order([
        { itemId: "elote", quantity: 3 },
        { itemId: "salsa", quantity: 99 },
        { itemId: "al-pastor", quantity: 7 },
      ]),
    );

    // 333 × 3 + 1 × 99 + 450 × 7
    expect(priced.total).toEqual({ minorUnits: 4248, currency: "USD" });
    expect(Number.isInteger(priced.total.minorUnits)).toBe(true);
  });

  it("keeps the lines in the order given", () => {
    const priced = priceOrder(
      catalog,
      order([
        { itemId: "salsa", quantity: 1 },
        { itemId: "al-pastor", quantity: 1 },
      ]),
    );

    expect(priced.lines.map((l) => l.itemId)).toEqual(["salsa", "al-pastor"]);
  });

  it("accepts quantities of 1 and 99", () => {
    expect(() =>
      priceOrder(
        catalog,
        order([
          { itemId: "elote", quantity: 1 },
          { itemId: "salsa", quantity: 99 },
        ]),
      ),
    ).not.toThrow();
  });

  describe("400 VALIDATION", () => {
    it("rejects empty lines", () => {
      expectApiError(order([]), 400, "VALIDATION");
    });

    it.each([0, 100, -1, 1.5])("rejects a quantity of %s", (quantity) => {
      expectApiError(order([{ itemId: "elote", quantity }]), 400, "VALIDATION");
    });

    it("rejects the same item in two lines", () => {
      expectApiError(
        order([
          { itemId: "elote", quantity: 1 },
          { itemId: "elote", quantity: 2 },
        ]),
        400,
        "VALIDATION",
      );
    });

    it.each([
      ["a missing body", undefined],
      ["a body that is not an object", "order"],
      ["a missing restaurantId", { lines: [{ itemId: "elote", quantity: 1 }] }],
      ["missing lines", { restaurantId: "taqueria-sol" }],
      ["a malformed restaurantId", order([], "Taqueria Sol")],
      ["a line without a quantity", order([{ itemId: "elote" }])],
      [
        "a quantity sent as a string",
        order([{ itemId: "elote", quantity: "2" }]),
      ],
    ])("rejects %s", (_name, request) => {
      expectApiError(request, 400, "VALIDATION");
    });
  });

  describe("422 VALIDATION", () => {
    it("rejects an unknown restaurant", () => {
      expectApiError(
        order([{ itemId: "elote", quantity: 1 }], "nowhere"),
        422,
        "VALIDATION",
      );
    });

    it("rejects a restaurant that has no menu", () => {
      expectApiError(
        order([{ itemId: "elote", quantity: 1 }], "no-menu"),
        422,
        "VALIDATION",
      );
    });

    it("rejects an unknown item", () => {
      expectApiError(
        order([
          { itemId: "elote", quantity: 1 },
          { itemId: "burrito", quantity: 1 },
        ]),
        422,
        "VALIDATION",
      );
    });

    it("prefers an unknown item over a sold-out one, wherever it is", () => {
      expectApiError(
        order([
          { itemId: "horchata", quantity: 1 },
          { itemId: "burrito", quantity: 1 },
        ]),
        422,
        "VALIDATION",
      );
    });
  });

  describe("409 CONFLICT", () => {
    it("rejects a sold-out item", () => {
      expectApiError(
        order([
          { itemId: "elote", quantity: 1 },
          { itemId: "horchata", quantity: 1 },
        ]),
        409,
        "CONFLICT",
      );
    });
  });

  it("does not let a caller change the catalog through the result", () => {
    const priced = priceOrder(
      catalog,
      order([{ itemId: "elote", quantity: 1 }]),
    );
    const line = priced.lines[0];
    if (line === undefined) throw new Error("expected a line");
    line.unitPrice.minorUnits = 0;

    expect(
      priceOrder(catalog, order([{ itemId: "elote", quantity: 1 }])).total
        .minorUnits,
    ).toBe(333);
  });
});

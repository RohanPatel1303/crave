# API

## Authentication

Every endpoint except `GET /health` requires an OIDC access token from the
configured identity provider, sent as a bearer token:

```http
Authorization: Bearer <access token>
```

| Endpoint | Auth |
| --- | --- |
| `GET /health` | public |
| `GET /me` | bearer token |
| `GET /restaurants` | bearer token |
| `GET /restaurants/{restaurantId}/menu` | bearer token |
| `POST /orders` | bearer token |
| everything else | bearer token |

New routes are protected by default because they are mounted after the
authentication middleware.

The server verifies the token's RS256 signature against the issuer's JWKS
(found through OIDC discovery), and checks its issuer, audience, and expiry. It
also requires the `sub` and `email` claims.

A missing, malformed, expired, or otherwise invalid token returns `401` with a
`WWW-Authenticate: Bearer` header and the error envelope below, with code
`UNAUTHORIZED` and the generic message `invalid token`. The specific reason is
written to server logs only. The token itself is never logged or returned.

A `401` means the client must re-authenticate: refresh or obtain a new access
token, then retry. The Dart client maps it to `UnauthorizedFailure`. Retrying
with the same token will not succeed.

### `GET /me`

Returns the authenticated user from the verified token:

```json
{
  "id": "user-123",
  "email": "user@example.test"
}
```

`id` is the token's `sub` claim and `email` is its `email` claim.

### `GET /restaurants`

Returns the restaurants available to the authenticated user:

```json
{
  "restaurants": [
    { "id": "taqueria-sol", "name": "Taqueria Sol", "cuisine": "Mexican" }
  ]
}
```

Restaurant IDs contain only lowercase letters, digits, and hyphens.

### `GET /restaurants/{restaurantId}/menu`

Returns the menu for the requested restaurant. The `restaurantId` path
parameter must contain only lowercase letters, digits, and hyphens.

```json
{
  "restaurantId": "taqueria-sol",
  "currency": "USD",
  "categories": [
    {
      "id": "tacos",
      "name": "Tacos",
      "items": [
        {
          "id": "al-pastor",
          "name": "Al pastor taco",
          "description": "Pork, pineapple, onion, cilantro",
          "price": { "minorUnits": 450, "currency": "USD" },
          "available": true
        }
      ]
    }
  ]
}
```

Menu requests support the `If-None-Match` request header. If the supplied
validator matches the current menu representation, the server returns
`304 Not Modified` without a response body.

Both `GET /restaurants` and menu responses carry an `ETag` and
`Cache-Control: private, no-cache`: clients may cache them but must
revalidate before reuse, and shared caches must not store them.

An ID that is syntactically valid but does not identify a restaurant returns
`404` with code `NOT_FOUND`. A malformed ID returns `400` with code
`VALIDATION`.

### `POST /orders`

Places an order. The request must carry an `Idempotency-Key` header whose
value is a UUID:

```http
POST /orders
Authorization: Bearer <access token>
Idempotency-Key: 6f1c2a4e-9b7d-4e3a-8c51-2d0f7a9e4b13
Content-Type: application/json
```

```json
{
  "restaurantId": "taqueria-sol",
  "lines": [{ "itemId": "al-pastor", "quantity": 2 }]
}
```

The client sends only item IDs and quantities. The server takes each line's
name and unit price from the restaurant's menu and computes the total.

A placed order returns `201 Created`:

```json
{
  "id": "ord_8f3a...",
  "restaurantId": "taqueria-sol",
  "status": "confirmed",
  "lines": [
    {
      "itemId": "al-pastor",
      "name": "Al pastor taco",
      "quantity": 2,
      "unitPrice": { "minorUnits": 450, "currency": "USD" }
    }
  ],
  "total": { "minorUnits": 900, "currency": "USD" },
  "createdAt": "2026-11-30T23:15:00Z"
}
```

`createdAt` is an ISO 8601 timestamp in UTC.

#### Idempotency

The server stores each `Idempotency-Key` with the user who sent it and the
response it returned, and keeps it for 48 hours. Within that time:

- A repeat with the same key and the same body returns the first response
  and does not place another order. Clients can therefore resend a request
  whose response was lost. This includes a `409` or `422` rejection, which is
  returned again with the repeat's own `requestId`. A `400` is not stored, so
  the key can still be used with a corrected body.
- A repeat with the same key and a different body returns `409` with code
  `CONFLICT`.

Bodies are compared after validation, with object keys sorted, so the same
order with its fields in a different order counts as the same body.

Generate a key once per order and send the same key on every attempt. See
[ADR 0012](adr/0012-writes-through-an-outbox.md).

#### Errors

| Problem | HTTP | Code |
| --- | ---: | --- |
| Missing or malformed `Idempotency-Key` | 400 | `VALIDATION` |
| `lines` is empty | 400 | `VALIDATION` |
| A `quantity` outside 1 to 99 | 400 | `VALIDATION` |
| The same `itemId` in more than one line | 400 | `VALIDATION` |
| Unknown `restaurantId` or `itemId` | 422 | `VALIDATION` |
| An item is sold out | 409 | `CONFLICT` |
| A reused key with a different body | 409 | `CONFLICT` |

## Errors

Successful responses keep their endpoint-specific JSON shape. Error responses
use a consistent JSON envelope:

```json
{
  "code": "VALIDATION",
  "message": "Request validation failed",
  "requestId": "req-123"
}
```

Every error response includes the request ID. The server reuses a reasonable
incoming `X-Request-Id` value or generates a new one, returns it in the
`X-Request-Id` response header, and includes it in request logs. Unexpected
errors are logged with their stack trace; their internal message and stack are
not returned to clients.

| Code | HTTP | Dart failure |
| --- | ---: | --- |
| `VALIDATION` | 400, 422 | `ValidationFailure` |
| `UNAUTHORIZED` | 401 | `UnauthorizedFailure` |
| `NOT_FOUND` | 404 | `ServerFailure` |
| `CONFLICT` | 409 | `ConflictFailure` |
| `INTERNAL` | 500 | `ServerFailure` |

`NOT_FOUND` maps to `ServerFailure` because the Dart client has no dedicated
not-found failure type, and this API does not need to introduce one yet.

The Dart mapping lives in
[`failure_mapping.dart`](../packages/data/api_client/lib/src/failure_mapping.dart);
update it together with this table.

# Crave

Crave is a food-discovery product for finding restaurants, dishes, and dining
experiences to match a person's tastes, mood, and location. This repository is
a Dart/Flutter monorepo: shared capabilities live in packages, runnable
applications live in apps, and dependency direction is checked as part of the
workspace's quality gates.

## Repository layout

```text
apps/       Runnable Flutter applications (customer_app)
packages/   Shared Dart and Flutter packages
tool/       Repository checks and development utilities
docs/adr/   Accepted architecture decision records
```

## Package layers

Packages may depend only on packages in lower-numbered layers. Packages in the
same layer cannot depend on one another. See
[ADR 0005: Layered package dependencies](docs/adr/0005-layered-package-dependencies.md).

| Layer | Packages | May depend on |
| --- | --- | --- |
| 0 | `packages/core` | External packages only; never Flutter |
| 1 | `packages/design_system`, `packages/data/api_client`, `packages/data/auth`, `packages/data/local_store` | Layer 0 and external packages |
| 2 | `packages/features/*`: `packages/features/auth` (`auth_feature`) | Layers 0 and 1, plus external packages |
| 3 | `apps/*` | Layers 0, 1, and 2, plus external packages |

The `tool/` package is repository tooling and is exempt from the product
dependency layers.

## Architecture decisions

| Number | Title | ADR |
| --- | --- | --- |
| 0001 | Record architecture decisions | [Read](docs/adr/0001-record-architecture-decisions.md) |
| 0002 | Monorepo with pub workspaces and Melos | [Read](docs/adr/0002-monorepo-with-pub-workspaces-and-melos.md) |
| 0003 | Expected failures are values, not exceptions | [Read](docs/adr/0003-errors-as-values.md) |
| 0004 | BLoC for application state | [Read](docs/adr/0004-bloc-for-state-management.md) |
| 0005 | Layered package dependencies | [Read](docs/adr/0005-layered-package-dependencies.md) |
| 0006 | Backend stack | [Read](docs/adr/0006-backend-stack.md) |
| 0007 | Hosted sign-in with OIDC | [Read](docs/adr/0007-hosted-sign-in-with-oidc.md) |
| 0008 | HTTP client behind an API client | [Read](docs/adr/0008-http-client-behind-api-client.md) |
| 0009 | Token storage and refresh | [Read](docs/adr/0009-token-storage-and-refresh.md) |
| 0010 | Local database with drift | [Read](docs/adr/0010-local-database-with-drift.md) |
| 0011 | Offline-first reads (accepted) | [Read](docs/adr/0011-offline-first-reads.md) |
| 0012 | Writes through an outbox | [Read](docs/adr/0012-writes-through-an-outbox.md) |

## Getting started

Install the Flutter SDK version pinned in `.fvmrc`, activate Melos, and resolve
the workspace. These commands work in both macOS Terminal and Windows
PowerShell:

```text
fvm install
dart pub global activate melos
fvm flutter pub get
```

To run the customer app, see [Run the app locally](#run-the-app-locally).

## Server

### Keycloak

The server needs an OIDC identity provider. Locally that is Keycloak in
Docker, which imports the `crave` realm from
[infra/keycloak/crave-realm.json](infra/keycloak/crave-realm.json) on a fresh
container. Start it from the repository root:

#### macOS (Terminal)

```bash
cd infra
cp .env.example .env   # first time only; set an admin password
docker compose up -d
```

#### Windows (PowerShell)

```powershell
Set-Location infra
Copy-Item .env.example .env   # first time only; set an admin password
docker compose up -d
```

Docker Desktop must be running before you start Keycloak. For details,
troubleshooting, and realm export instructions, see
[infra/README.md](infra/README.md).

Keycloak is ready when
`http://localhost:8081/realms/crave/.well-known/openid-configuration` returns
JSON. The admin console is at http://localhost:8081/admin, and you sign in
with the `KC_BOOTSTRAP_ADMIN_*` values from `infra/.env`. Those values only
take effect when the container is first created.

> **Dev only.** The realm file contains the realm's private signing keys and a
> demo user, and the `crave-dev-cli` client allows the password grant. Never
> import this realm or copy that client into a shared, staging or production
> Keycloak. See [infra/README.md](infra/README.md) for details and for
> re-exporting the realm after changes.

### API

Install dependencies and start the Node.js API in development mode:

#### macOS (Terminal)

```bash
cd server
npm ci
export OIDC_ISSUER=http://localhost:8081/realms/crave
export OIDC_AUDIENCE=crave-api
npm run dev
```

#### Windows (PowerShell)

```powershell
Set-Location server
npm ci
$env:OIDC_ISSUER = "http://localhost:8081/realms/crave"
$env:OIDC_AUDIENCE = "crave-api"
npm run dev
```

`OIDC_ISSUER` and `OIDC_AUDIENCE` are required. The server uses OIDC discovery
at the issuer URL to find its JWKS endpoint, so the configured identity
provider must be reachable when the server starts.

### Local sign-in

> These commands use `crave-dev-cli`, a **dev-only** client with the password
> grant enabled. Never use it or its configuration outside local development;
> see [infra/README.md](infra/README.md).

With [Keycloak](#keycloak) and the [API](#api) running, use the commands for
your shell.

#### macOS (Terminal)

Find the token endpoint in the discovery document:

```sh
curl -s http://localhost:8081/realms/crave/.well-known/openid-configuration \
  | jq -r .token_endpoint
```

Get an access token for the demo user. `read -s` keeps the password out of
your shell history:

```sh
read -s 'DEMO_PASSWORD?Password for demo@crave.dev: '; echo
TOKEN=$(curl -s -X POST \
  http://localhost:8081/realms/crave/protocol/openid-connect/token \
  -d grant_type=password \
  -d client_id=crave-dev-cli \
  -d username=demo@crave.dev \
  --data-urlencode "password=$DEMO_PASSWORD" \
  -d scope=openid \
  | jq -r .access_token)
```

Read the claims locally. Check `iss`, `aud` (must include `crave-api`), `sub`
and `exp`:

```sh
echo "$TOKEN" \
  | jq -R 'split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson'
```

Call the API. A fresh token returns `200` with the user's `id` and `email`:

```sh
curl -i -H "Authorization: Bearer $TOKEN" http://localhost:8080/me
```

#### Windows (PowerShell)

Find the token endpoint in the discovery document:

```powershell
$discovery = Invoke-RestMethod `
  -Uri "http://localhost:8081/realms/crave/.well-known/openid-configuration"
$discovery.token_endpoint
```

Get an access token. PowerShell prompts for the demo password without echoing
it or placing it in shell history:

```powershell
$securePassword = Read-Host "Password for demo@crave.dev" -AsSecureString
$passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
try {
  $demoPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($passwordPointer)
  $tokenResponse = Invoke-RestMethod `
    -Uri $discovery.token_endpoint `
    -Method Post `
    -ContentType "application/x-www-form-urlencoded" `
    -Body @{
      grant_type = "password"
      client_id = "crave-dev-cli"
      username = "demo@crave.dev"
      password = $demoPassword
      scope = "openid"
    }
  $TOKEN = $tokenResponse.access_token
} finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
  Remove-Variable demoPassword, securePassword -ErrorAction SilentlyContinue
}
```

Read the claims locally. Check `iss`, `aud` (must include `crave-api`), `sub`
and `exp`:

```powershell
$payload = $TOKEN.Split('.')[1].Replace('-', '+').Replace('_', '/')
switch ($payload.Length % 4) {
  2 { $payload += '==' }
  3 { $payload += '=' }
}
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) |
  ConvertFrom-Json
```

Call the API. A fresh token returns the user's `id` and `email`:

```powershell
Invoke-RestMethod `
  -Uri "http://localhost:8080/me" `
  -Headers @{ Authorization = "Bearer $TOKEN" }
```

Access tokens last 5 minutes. Calling `/me` again after that returns `401`
with `"code": "UNAUTHORIZED"`.

Run the server tests and coverage gate with `npm test` from `server/`. This
command works in both macOS Terminal and Windows PowerShell. Other checks are
available with `npm run lint`, `npm run format:check`, and `npm run typecheck`.

## Run the app locally

The customer app's `dev` flavor signs in through the local Keycloak and calls
the local API, so start both first. You can run it on Android (an emulator or
a phone connected over USB) or on an iOS simulator. iOS builds need macOS with
Xcode.

1. Start [Keycloak](#keycloak) and the [API](#api).
2. Start a device and make the computer's `localhost` reachable from it. The
   app's `dev` configuration calls `localhost:8080` (API) and `localhost:8081`
   (Keycloak), and those must reach your computer.

   **Android:** start an emulator, or connect a phone over USB. On the device,
   `localhost` means the device itself; `adb reverse` makes its
   `localhost:8080` and `localhost:8081` reach your computer instead. The
   [customer app README](apps/customer_app/README.md#why-dev-uses-localhost-and-adb-reverse)
   explains why the app uses `localhost` rather than `10.0.2.2`.

   ```text
   adb reverse tcp:8080 tcp:8080
   adb reverse tcp:8081 tcp:8081
   ```

   The forwarding is lost when the emulator restarts, so run these again
   after each restart. `adb` lives in the Android SDK's `platform-tools`
   folder: `~/Library/Android/sdk/platform-tools` on macOS and
   `%LOCALAPPDATA%\Android\Sdk\platform-tools` on Windows. Add that folder to
   your `PATH` if the command is not found.

   **iOS:** start a simulator with `open -a Simulator`. The simulator shares
   your Mac's network, so its `localhost` is already your Mac and no
   forwarding is needed. A physical iPhone cannot reach your Mac's
   `localhost`, so use the simulator for `dev`.

3. Run the app. On Android this command works in both macOS Terminal and
   Windows PowerShell; on iOS, run it in macOS Terminal. If more than one
   device is running, add `-d <device id>` from `fvm flutter devices`.

   ```text
   cd apps/customer_app
   fvm flutter run --flavor dev --dart-define-from-file=config/dev.json
   ```

   `--flavor dev` selects the Android `dev` flavor or the iOS `dev` scheme.
   The app stops at launch if `--flavor` is missing or does not match
   `FLAVOR` in the config file.

4. Tap **Sign in** and sign in as `demo@crave.dev`, the demo user from
   [Local sign-in](#local-sign-in). The app returns to its home page and shows
   the user's email address.

![Signing in on the Android emulator: the app opens the Keycloak sign-in page, returns to the home page showing demo@crave.dev, and the Keycloak admin console lists the new session](docs/media/sign-in-demo.gif)

## Quality gates

Run these commands from the repository root. They work in both macOS Terminal
and Windows PowerShell:

```text
fvm dart format --set-exit-if-changed .
fvm dart analyze --fatal-infos
fvm dart run melos run deps:check
fvm dart run melos run test
fvm dart run melos run coverage:gate
```

The dependency-layer check is also included in `melos run analyze`. Tests
generate LCOV reports; the coverage gate requires at least 80% total line
coverage by default. Set `COVERAGE_THRESHOLD` or pass `--threshold <0-100>` to
override it.

## Roadmap

- [x] **Phase 1 — Workspace foundation:** pub workspaces, Melos scripts,
  dependency-layer checks, and CI.
- [x] **Phase 2 — Shared foundations:** core result/error/configuration
  primitives and reusable design-system components.
- [ ] **Phase 3 — Customer app MVP:**
  - [x] App scaffold: bootstrap with a flavor check and global error
    handling, router, app shell and home page.
  - [x] Networking: `ApiClient` with auth headers, request IDs, safe logging,
    HTTP error mapping, and refresh-and-retry once on `401`.
  - [x] Sign-in: Keycloak sign-in through AppAuth, secure token storage,
    single-flight refresh, `AuthBloc`, and redirects by sign-in state; the
    API verifies access tokens and serves `/me`.
  - [x] Flavors: `dev`, `staging` and `prod` on Android and iOS.
  - [ ] Food-discovery experience.
- [ ] **Phase 4 — Product expansion:** staff-facing application and
  production-readiness work.

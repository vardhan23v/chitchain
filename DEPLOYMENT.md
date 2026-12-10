# Deployment — Vercel (frontend) + Render (backend, AI agent, PostgreSQL)

Migrated from Railway on 2026-12-10/11 (branch `migration/vercel-render`, not yet merged to `main`).
Everything below was provisioned CLI-only: Vercel CLI, Render CLI + Render API, GitHub CLI. No dashboard
configuration was used. Secrets were never printed or committed.

## Production architecture

| Piece | Provider / service | Production URL | Source / config |
|---|---|---|---|
| Frontend (Next.js 14) | Vercel project `chitchain-mst` (team `vardhan23vs-projects`) | https://chitchain-theta.vercel.app | Root directory `frontend`, Node 22.x, install `npm ci`, build `npm run build`; Git-connected (branch pushes → preview, `main` → production) |
| Backend (Express + Prisma; indexer, keeper, autopilot, AI-bidding loop in-process) | Render Web Service `chitchain-backend` (`srv-dcdg54h42hec73c10qp0`) | https://chitchain-backend.onrender.com (`/health` for status) | `rootDir: backend`, build `NODE_ENV=development npm ci --include=dev && npm run build`, start `npx prisma db push --skip-generate && node dist/index.js`, health check `/health`, **1 instance** (a second indexer/keeper would double-submit settlements) |
| AI bidding crew (FastAPI + CrewAI) | Render Web Service `chitchain-ai-agent` (`srv-dcdg5ru1egvs73absecg`) | https://chitchain-ai-agent.onrender.com (`/health`, `POST /evaluate`) | `rootDir: agent`, Python 3.12.7, build `pip install -r requirements.txt`, start `uvicorn main:app --host 0.0.0.0 --port $PORT`. It only *proposes*; the Node risk guard validates and executes. No keys on this service, ever. |
| PostgreSQL 18 | Render Postgres `chitchain-db` (`dpg-dcdg4d68bjmc738p8h7g-a`), region `ohio` (same as both services) | internal host via `DATABASE_URL`; external string: Render API `GET /v1/postgres/<id>/connection-info` | Schema from `backend/prisma/schema.prisma` (`prisma db push` on start, **without** `--accept-data-loss`) |

Smart contract unchanged: `0x4096bDd55345CD98b4168d70A8595E544eEDCBFd`, chain `91562037`, `START_BLOCK=5802569`
(see `deployments/mstTestnet.json`). The indexer rebuilt the chain-derived tables from `START_BLOCK` and
caught up to chain head (205 events) — that part needs no dump. Off-chain rows (users, sessions, mandates,
audit, …) started empty because the Railway source was unreachable (see *Open items*).

> **Domain warning:** `https://chitchain.vercel.app` is a *different, older Aptos-based app* — it is not
> this project and nothing should point at it. Our production domain is `chitchain-theta.vercel.app`
> (Vercel assigned it because `chitchain.vercel.app` was already taken globally). The backend CORS also
> allows this project's `*.vercel.app` deployment hosts (previews) — see `backend/src/index.ts`.

## Interim free plans — read this before relying on the above

The Render account had no payment method (`need_payment_info` on every paid plan; only the account owner
can add one — no CLI/API can). At the owner's direction (2026-12-11) everything runs on **free** plans
for now, with two hard consequences:

- **Free web services spin down** after ~15 minutes without inbound HTTP. The backend's indexer/keeper/
  autopilot loops pause while spun down and resume on the next request (cold start ~30–60 s). The agent
  likewise cold-starts (~10 s+), which exceeds the backend's 20 s crew-evaluate timeout, so agent calls
  fall back to the deterministic rules until the agent is warm.
- **Free Postgres expires 2027-01-09** (30 days after creation). Upgrade or dump-and-restore before then.

**Paid upgrade (one place):** edit the three `plan:` fields in [`render.yaml`](render.yaml)
(backend `starter`, agent `standard`, database `0.5c-1g`), then update the live services to match:

```bash
render services update srv-dcdg54h42hec73c10qp0 --plan starter
render services update srv-dcdg5ru1egvs73absecg --plan standard
render postgres update chitchain-db --plan 0.5c-1g   # plan flag name per `render postgres update --help`
```

## Why the services were created individually (not via Blueprint sync)

`render.yaml` is the maintained infra-as-code spec and validates clean (`render blueprints validate`).
Creating the Blueprint *instance* via `POST /v1/blueprints` was attempted with six payload variants
(flat/wrapped, `repo`/`repoUrl`/`repoURL`/slug, with/without `path`): the API consistently answered
`400 "repo is required"` for this CLI-session API key, and the service-create API rejects blueprint-only
env references (`fromDatabase` → `400 "missing environment variable value"`). So the same spec was
applied via the Render CLI/API directly (Postgres create → service creates → `DATABASE_URL` from
`GET /v1/postgres/<id>/connection-info`). If you later sync the Blueprint from the dashboard, first
delete or link the existing `chitchain-*` services to avoid name conflicts — or just keep managing via
CLI against `render.yaml` as the reference.

## Environment variables

Inventory from `.env.example` + `backend/src/config.ts` + `agent/*.py` + `frontend/lib/chain.ts`.
Status as of the migration: ✅ set · ⏳ pending (needs the values from the owner — see *Open items*).

### Backend (`chitchain-backend`, Render)

Set ✅: `NODE_VERSION=22`, `NODE_ENV=production`, `MST_RPC_URL`, `MST_CHAIN_ID=91562037`,
`CHITCHAIN_ADDRESS`, `TREASURY_ADDRESS`, `START_BLOCK=5802569`, `EXPLORER`, `LLM_BASE_URL`, `LLM_MODEL`,
`SESSION_TTL_SEC`, `NONCE_TTL_SEC`, `DATABASE_URL` (internal connection string), `SESSION_SECRET`
(freshly generated — rotate to the original once recovered; sessions are already empty in the fresh DB),
`FRONTEND_ORIGIN=https://chitchain-theta.vercel.app`, `AI_AGENT_URL=https://chitchain-ai-agent.onrender.com`.

Pending ⏳ (degraded until set — keeper can't settle, demo wallets off, health shows `keeper: null`):
`DEPLOYER_PRIVATE_KEY`, `KEEPER_PRIVATE_KEY`, `RISK_ORACLE_PRIVATE_KEY`, `AGENT_WALLET_KEYS`, `LLM_API_KEY`,
`PLATFORM_ADMIN_ADDRESSES`, `AUTH_DOMAIN` (optional; defaults to the `FRONTEND_ORIGIN` host),
`ADMIN_LOGIN_USER`, `ADMIN_LOGIN_PASSWORD_HASH`, `CORS_EXTRA_ORIGINS` (optional).

### AI agent (`chitchain-ai-agent`, Render)

Set ✅: `PYTHON_VERSION=3.12.7`, `MODEL=groq/qwen/qwen3.8-27b`, `CHITCHAIN_API_URL=https://chitchain-backend.onrender.com`.
Pending ⏳: `GROQ_API_KEY` (until set, `/evaluate` returns `503 NO_LLM` and the backend's deterministic
fallback decides — by design). `PORT` is injected by Render.

### Frontend (Vercel, production + preview) — all public, safe to list

✅ `NEXT_PUBLIC_CHITCHAIN_ADDRESS=0x4096bDd55345CD98b4168d70A8595E544eEDCBFd`, `NEXT_PUBLIC_CHAIN_ID=91562037`,
`NEXT_PUBLIC_RPC_URL=https://testnetrpc.mstblockchain.com`,
`NEXT_PUBLIC_API_URL=https://chitchain-backend.onrender.com`, `NEXT_PUBLIC_EXPLORER=https://testnet.mstscan.com`.
No secrets on Vercel; no `localhost` fallback survives in the deployed bundle (verified by grep).

### Setting the pending values (owner, once recovered from the old Railway project)

```bash
# Render API key: dashboard → Account Settings → API Keys (or the key stored by `render login`). Never commit it.
export RENDER_API_KEY='…'
scripts/render-env.sh chitchain-backend KEEPER_PRIVATE_KEY='…' DEPLOYER_PRIVATE_KEY='…'   # values are never echoed
scripts/render-env.sh chitchain-backend AGENT_WALLET_KEYS='…' PLATFORM_ADMIN_ADDRESSES='0x…'
scripts/render-env.sh chitchain-ai-agent GROQ_API_KEY='…'
# Changing Render env vars does NOT redeploy by itself — trigger one (or `render restart` after a deploy):
render deploys create srv-dcdg54h42hec73c10qp0   # check `render deploys --help` for the exact form
printf %s '…' | vercel env add NEXT_PUBLIC_API_URL production   # only if the backend URL ever changes
```

## Database: restoring the Railway dump when it becomes available

The Railway production URLs (`*.up.railway.app`) already returned `404 Application not found` and the
logged-in Railway account (`vardhan23v2005@gmail.com`) has no `chitchain` project, so no dump could be
taken during the migration. To restore later (source is only read; dump kept on disk first):

```bash
# External access needs your egress IP allow-listed (check the error from `render psql`, or):
render postgres update chitchain-db --ip-allow-list "cidr=<your-ip>/32,description=local-dev-ops"
SOURCE_DATABASE_URL='postgres://…old Railway DATABASE_PUBLIC_URL…' \
TARGET_DATABASE_URL='…' \
  scripts/migrate-db.sh            # dumps, prompts, restores (--clean), prints source/target row counts
```

(The Render external connection string comes from `GET /v1/postgres/dpg-dcdg4d68bjmc738p8h7g-a/connection-info`
with the Render API key — see `scripts/migrate-db.sh` header.) After restoring: `cd backend && npm run db:smoke`,
confirm `/health` `lastIndexedBlock` resumes from the restored `meta.last_block`, and **remove the IP
allow-list entry** (`render postgres update chitchain-db --clear-ip-allow-list`) if it was only for this.

Until then: take periodic `pg_dump` backups of `chitchain-db` to private storage (the free-plan expiry
above makes this load-bearing), e.g. `pg_dump --format=custom --dbname="$TARGET_DATABASE_URL" --file=backup.dump`.

## Verification performed (2026-12-11, production endpoints)

- Local gates: frontend typecheck + lint + production build ✅; backend typecheck ✅, 68/68 tests ✅, build ✅,
  `prisma validate` ✅; agent on Python 3.12: install ✅, 5/5 pytest ✅, boot + `/health` ✅.
  (Local Python 3.15 cannot install `crewai>=0.80` — 3.12 is the supported runtime, as on Render.)
- `GET https://chitchain-backend.onrender.com/health` → `ok:true`, chain `91562037`, contract preserved,
  `lastIndexedBlock` at chain head, `indexerHealthy:true`, loops (keeper/autopilot/aiBidding/indexer) ticking.
- `GET https://chitchain-ai-agent.onrender.com/health` → ok; `POST /evaluate` without a Groq key → `503 NO_LLM`
  (backend deterministic fallback engages, covered by unit tests).
- Frontend: all routes on `chitchain-theta.vercel.app` return 200; deployed JS contains the Render backend
  URL and contract address, no `localhost:4000`.
- CORS: preflight from the production origin and from a deployment-host origin both allowed.
- `POST /auth/nonce` returns a login message with `Domain: chitchain-theta.vercel.app` (wrong-domain bug
  caught and fixed during verification). Full wallet-sign login needs a real browser wallet — not automatable here.
- SSE (`GET /ai/bidding/stream/:id`): route mounted (404 JSON for unknown id; stream needs a real bid agent,
  which needs the pending secrets/demo wallets). The handler sends `: ping` heartbeats, which keep Render's
  proxy from idling the connection out.
- Direct DB check via `render psql`: all 16 tables present, `events=205`, `meta.last_block` at head.

## Rollback

The old Railway stack was **already gone before this migration started** (all three `*.up.railway.app`
URLs 404; no `chitchain` project in the account), so there is nothing to roll back *to* on Railway unless
the owner restores access to that account/project. The preserved Railway-era config is in git history
(`backend/railway.json`, `frontend/railway.json`, `agent/railway.json` on `main`).

Rollback within the new architecture (code-level):

```bash
# Backend/agent: redeploy the previous commit
git checkout <previous-good-commit> -- backend agent   # or reset the branch and push
render deploys create srv-dcdg54h42hec73c10qp0         # + srv-dcdg5ru1egvs73absecg for the agent
# Frontend: promote the previous Vercel deployment (instant, no rebuild)
vercel rollback https://chitchain-theta.vercel.app     # see `vercel rollback --help`
```

Database rollback: restore the latest `pg_dump` with `pg_restore --clean --if-exists` (see
`scripts/migrate-db.sh`). Never `prisma db push --accept-data-loss` in production — the start command
deliberately omits that flag so schema drift fails the deploy instead of destroying data.

## Day-2 operations

```bash
vercel ls chitchain-mst                                   # deployments (linked project)
vercel inspect chitchain-theta.vercel.app                 # current production deployment
render logs --resources srv-dcdg54h42hec73c10qp0 --limit 100 --output text   # backend logs (add --type build for build logs)
render logs --resources srv-dcdg5ru1egvs73absecg --limit 100 --output text   # agent logs
curl https://chitchain-backend.onrender.com/health        # chain, indexer cursor, loop health, crew reachability
curl https://chitchain-ai-agent.onrender.com/health       # model + llm configured?
render psql chitchain-db -c "SELECT count(*) FROM events;"   # DB smoke (needs IP allow-listed)
```

Deploys: Vercel is Git-connected — pushing `migration/vercel-render` builds a preview, merging to
`main` promotes production. Render services have `autoDeploy: yes` on the same branch, but the
2026-12-11 docs push did **not** trigger Render deploys (the Render GitHub App appears not to have
webhook access to this repo — an account-level grant only the owner can approve in GitHub/Render
settings). Until that grant exists, deploy Render manually after pushing:

```bash
render deploys create srv-dcdg54h42hec73c10qp0   # backend — check `render deploys --help` for exact form
render deploys create srv-dcdg5ru1egvs73absecg   # agent
```

`main` was intentionally not touched by the migration.

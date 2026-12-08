# Hongandi

**Durable, shared project memory for AI coding agents.**

[![Tests](https://github.com/oussissa123/amem/actions/workflows/tests.yml/badge.svg)](.github/workflows/tests.yml)
License: [Hongandi Community License 1.0](LICENSE) (source-available)

---

## 1. What is Hongandi?

Hongandi is a **memory server for software projects**. It stores what a team learns while building and running a project (incidents, decisions, conventions, architecture, procedures, lessons) and serves it to every AI agent and developer who works on that project, through **MCP**, a **REST API** and a **CLI**.

What makes it different:

- **The memory belongs to the project**, not to an agent, a session, a chat or an orchestrator. A Claude Code session, a Codex run and a Multica agent working on the same repositories all read and write the same memory.
- **Structured, sourced knowledge**, not free-floating chat snippets. Each entry has a type, a status (`proposed`, `confirmed`, `disputed`…), a confidence level, sources and a version history.
- **Files are the source of truth.** Knowledge is stored as Markdown files with front matter. PostgreSQL only holds indexes and operational data, and can be rebuilt from the files at any time.
- **Built for retrieval in one call.** An agent gets ranked, sourced summaries from a single `memory_search`, and reads the details only if it needs them.
- **No lock-in.** No mandatory cloud, no mandatory LLM or embeddings provider, no mandatory agent platform.

## 2. Why project memory?

AI agents start every task with no memory. They re-diagnose an incident that was solved last month, re-open a decision the team already made, ignore the team's conventions and fall into the same pitfalls. What they learn disappears when the session ends.

The usual workarounds do not scale:

| Workaround | Limit |
|---|---|
| `CLAUDE.md` / `AGENTS.md` files | Static, hand-maintained, loaded in full into every context, no search, no history |
| Chat or session memory | Tied to one tool and one user; lost when you switch agent or machine |
| Wikis, tickets, commit history | Not written for agents; finding the right page takes many tool calls |
| Personal memory layers | Built around a user's preferences, not around a codebase shared by a team |

Hongandi gives a project **one shared, curated memory** that any agent can query before acting and enrich after finishing a task, with the same safeguards a team applies to its own knowledge: sources, review, statuses and history.

## 3. Architecture

```mermaid
flowchart TB
  subgraph Consumers
    direction LR
    MUL["Orchestrators<br/>(Multica, …)"]
    AG["Direct agents<br/>(Claude Code, Codex, any MCP client)"]
    HUM["Humans<br/>(CLI, scripts)"]
  end

  subgraph Hongandi["hongandi (single Go binary)"]
    direction TB
    ACC["Access layer<br/>MCP stdio · MCP HTTP (/mcp) · REST (/v1) · CLI"]
    SVC["Service layer<br/>identity · project resolution · permissions · validation"]
    SRCH["Search<br/>exact + full-text (FR/EN) + semantic, fused with RRF"]
    ACC --> SVC --> SRCH
  end

  subgraph Storage
    direction LR
    FILES[("Markdown files<br/>canonical knowledge + history")]
    PG[("PostgreSQL + pgvector<br/>indexes, embeddings,<br/>tokens, grants, audit")]
  end

  EMB["Embeddings provider (optional)<br/>Ollama · any OpenAI-compatible API"]

  MUL --> ACC
  AG --> ACC
  HUM --> ACC
  SVC --> FILES
  SVC --> PG
  SRCH --> PG
  SVC -. background .-> EMB
```

| Component | Role |
|---|---|
| **Go** | One static binary: CLI, MCP server (stdio), HTTP server (REST + MCP over Streamable HTTP) |
| **Markdown files** | Canonical store, one file per knowledge entry, plus its version history. Readable, diffable, easy to back up |
| **PostgreSQL** | Derived data (metadata, chunks, full-text indexes, project map) and operational data (tokens, grants, audit). Derived data is rebuilt with `hongandi index rebuild` |
| **pgvector** | Optional semantic channel. Without it, Hongandi runs in lexical mode and says so (`degraded: ["semantic"]`) |
| **MCP** | The primary interface for agents: 10 `memory_*` tools, with built-in usage instructions |

Two deployment modes:

- **Local**: agents launch `hongandi mcp` over stdio; the binary talks to a local PostgreSQL.
- **Shared server**: `hongandi serve` exposes `/v1` and `/mcp` with one Bearer token per agent or person, and role-based grants per project (`reader`, `contributor`, `curator`, `admin`).

The detailed design is in the specifications (in French): [general](docs/00-specification-generale.md) · [functional](docs/01-specification-fonctionnelle.md) · [technical](docs/02-specification-technique.md).

## 4. How it works

### Storage

A **project** groups one or more Git repositories. Each piece of knowledge has a readable key (`INC-2026-001`, `DEC-2026-003`…) and one of eight types:

| Type | Prefix | Example |
|---|---|---|
| `incident` | `INC` | "Redis connection refused after deployment": cause, fix, severity, resolution |
| `decision` | `DEC` | "We use ULIDs instead of UUIDs": context, options, consequences |
| `architecture` | `ARC` | How the billing pipeline is split into services |
| `component` | `CMP` | What the `auth-gateway` module owns and depends on |
| `convention` | `CNV` | Error-handling and naming rules |
| `lesson` | `LSN` | A pitfall worth remembering |
| `procedure` | `PRC` | How to rotate the database credentials |
| `note` | `NOTE` | Anything else worth keeping |

Every entry carries an `abstract` (one sentence), an `overview` and a full body, together with topics, components, technologies, exact keywords (error messages, codes), sources and typed relations (`caused_by`, `fixes`, `duplicates`, `contradicts`…). Writes are versioned, and concurrent updates are detected rather than silently lost. Secrets are detected and rejected before anything is stored.

### Organization

- **Three reading levels** keep the context small: the **project map** (L0, `memory_overview`), **search results** made of sourced summaries (L1), and the **full entry** (L2, `memory_read`).
- **Statuses** separate facts from hypotheses. Anything an agent records starts as `proposed`. Only a curator, or verifiable proof, makes it `confirmed`. Obsolete, superseded and rejected entries are hidden from search by default.
- **Project isolation**: no read or write ever crosses projects.

### Search

`memory_search` combines several channels and fuses them with Reciprocal Rank Fusion (RRF):

1. **Exact match** on keys, keywords and error messages
2. **Full-text search** in French and English (accent-insensitive)
3. **Semantic search** with multilingual embeddings (optional)
4. **Structured filters** (type, component, status…), with a boost for recent entries

Weights, thresholds and the duplicate-detection level can be set per project. `hongandi eval` measures quality (Recall@k, Precision@k, MRR, nDCG@10, latency) on your own query set and compares runs.

### Retrieval

The project is **resolved automatically** from the Git remote of the agent's working directory (or of its subdirectories, for multi-repository tasks), so an agent does not need to know which project it works on. A typical agent loop:

1. **Start of a task**: `memory_overview` → the project map.
2. **Before diagnosing or deciding**: `memory_search` with the exact error or the question → ranked summaries; `memory_read` for the details.
3. **End of a task**: `memory_record` the cause and fix, the decision or the pitfall, with its sources.

| MCP tool | Purpose |
|---|---|
| `memory_projects` | Accessible projects and the resolved project |
| `memory_overview` | Project map (L0) |
| `memory_search` | Ranked, sourced summaries (L1) |
| `memory_read` | Full entry (L2) |
| `memory_related` | Linked entries |
| `memory_record` | Create an entry |
| `memory_update` | Update an entry (versioned) |
| `memory_set_status` | Confirm, dispute, mark obsolete or superseded… |
| `memory_ingest` | Store raw material for later extraction |
| `memory_feedback` | Mark a result as useful, not useful, wrong or outdated |

## 5. Integrations

`hongandi adapter install` writes the MCP configuration and an instruction block telling the agent when to use its memory.

**Claude Code**: writes `.mcp.json` and a block in `CLAUDE.md`:

```bash
hongandi adapter install claude-code --dir ~/projects/shop/api
```

**Codex**: adds `[mcp_servers.hongandi]` to `~/.codex/config.toml` and a block in `AGENTS.md`:

```bash
hongandi adapter install codex --dir ~/projects/shop/api
```

**Multica**: prints the `mcp_config` to paste into the agent's settings, plus the instruction block. Use stdio mode (Hongandi installed next to each Multica daemon) or HTTP mode (a shared server and one token per agent):

```bash
hongandi adapter install multica --agent "Senior Developer"
hongandi -p shop adapter install multica --agent "Senior Developer" --mode http --server https://hongandi.internal
```

**Any other MCP client**: run `hongandi mcp` (stdio) or connect to `https://<server>/mcp` with a Bearer token. Without MCP, use the REST API (`/v1`) or the CLI (`--json`).

Check an integration the way an agent would (starts `hongandi mcp`, calls `memory_projects` and `memory_overview`):

```bash
hongandi adapter check --dir ~/projects/shop/api
```

## 6. Quick Start

### Option A: Docker Compose (shared server)

Starts PostgreSQL (with pgvector) and the Hongandi server (REST `/v1`, MCP `/mcp`) on `http://127.0.0.1:7420`:

```bash
docker compose up -d --build
docker compose exec hongandi hongandi init shop --name Shop --repo https://github.com/acme/shop-api
docker compose exec hongandi hongandi token create agent:multica/dev-senior   # the token is shown once
docker compose exec hongandi hongandi grant agent:multica/dev-senior shop contributor
```

`HONGANDI_DB_PASSWORD` sets the database password; `HONGANDI_HTTP_BIND=0.0.0.0` exposes the server on the network.

### Option B: local binary

```bash
make db        # local PostgreSQL on 127.0.0.1:5433
make build     # builds bin/hongandi (Go runs in Docker)

bin/hongandi init shop --name Shop --description "E-commerce platform" \
  --repo git@github.com:acme/shop-api.git --repo https://github.com/acme/shop-mobile
bin/hongandi adapter install claude-code --dir ~/projects/shop/api
```

Canonical files live in `~/.local/share/hongandi/projects/<project>/` (override with `HONGANDI_ROOT`).

### Enable semantic search (optional)

Without configuration, Hongandi searches in lexical mode. With an embeddings provider, it adds a multilingual semantic channel. With Ollama:

```bash
docker compose --profile ollama up -d ollama
docker compose exec ollama ollama pull bge-m3
HONGANDI_EMBEDDINGS_PROVIDER=ollama docker compose up -d hongandi
docker compose exec hongandi hongandi embed sync     # embeds existing knowledge
```

Any OpenAI-compatible endpoint works as well:

```bash
export HONGANDI_EMBEDDINGS_PROVIDER=openai HONGANDI_EMBEDDINGS_MODEL=text-embedding-3-small HONGANDI_EMBEDDINGS_API_KEY_ENV=OPENAI_API_KEY
```

Embeddings are computed in the background after each write. If the provider is down, neither writes nor lexical search are blocked.

### CLI at a glance

```bash
hongandi overview
hongandi search "dial tcp 127.0.0.1:6379: connect: connection refused"
hongandi read INC-2026-001
hongandi record incident --from incident.md
hongandi status DEC-2026-001 confirmed --reason "approved in review"
hongandi index rebuild -p shop
```

Identity: a human at the terminal is `human:<user>` (local admin). A process launched by an agent (Multica, Claude Code, Codex) is detected as `agent:…` with the `contributor` role, so it cannot confirm its own knowledge. `HONGANDI_PRINCIPAL` forces the identity.

<details>
<summary><b>Configuration reference</b></summary>

| Variable | Default |
|---|---|
| `HONGANDI_DATABASE_URL` | `postgres://hongandi:hongandi@127.0.0.1:5433/hongandi?sslmode=disable` |
| `HONGANDI_ROOT` | `~/.local/share/hongandi/projects` |
| `HONGANDI_PROJECT` | none (resolved from the Git repository) |
| `HONGANDI_PRINCIPAL` | detected (`human:<user>` or `agent:…`) |
| `HONGANDI_LISTEN` | `127.0.0.1:7420` (`hongandi serve`) |
| `HONGANDI_EMBEDDINGS_PROVIDER` | none (lexical); `ollama` or `openai` |
| `HONGANDI_EMBEDDINGS_BASE_URL` | `http://localhost:11434` (ollama), `https://api.openai.com/v1` (openai) |
| `HONGANDI_EMBEDDINGS_MODEL` | `bge-m3` (ollama); required for openai |
| `HONGANDI_EMBEDDINGS_API_KEY_ENV` | none (name of the variable holding the key) |
| `HONGANDI_EMBEDDINGS_DIMS` | none (dimension requested from an OpenAI provider) |
| `HONGANDI_EMBEDDINGS_QUERY_PREFIX` / `_DOCUMENT_PREFIX` | none (e.g. `query: ` / `passage: ` for e5) |
| `HONGANDI_EMBEDDINGS_QUERY_TIMEOUT` | `1s` (beyond that, lexical mode for this search) |

Per-project search tuning in `project.yaml`:

```yaml
search:
  weights: {lexical: 1.0, semantic: 1.0}
  semantic_min_similarity: 0.45   # calibrate per model with hongandi eval
  duplicate_threshold: 0.92
  freshness_half_life_days: 365
```

Evaluation set:

```yaml
# eval.yaml
project: shop
k: 3
cases:
  - query: "dial tcp 127.0.0.1:6379: connect: connection refused"
    expected: [INC-2026-001]
  - query: "monthly reports are slow"
    expected: [INC-2026-004]
  - query: "kubernetes ingress certificate"   # no result expected
    expected: []
```

```bash
bin/hongandi eval run eval.yaml -o eval-bge-m3.json
bin/hongandi eval run eval.yaml --compare eval-bge-m3.json
```

</details>

## 7. Use Cases

- **An incident comes back.** A deployment fails with `connection refused` on Redis. Before investigating, the agent searches the exact error and finds `INC-2026-001`: same symptom three months ago, root cause, fix, and the commit that applied it. Minutes instead of hours.
- **Keeping past decisions.** An agent is about to switch to UUIDs. Search returns `DEC-2026-003` ("ULIDs for sortable keys", confirmed in review). The agent follows the decision, or explicitly proposes to supersede it.
- **Team conventions.** Error-handling, logging and naming rules are stored as `convention` entries and surface when relevant, instead of bloating every prompt with a long `CLAUDE.md`.
- **Handover between agents.** A Multica agent fixes a bug and records the lesson. The next day, a developer's Claude Code session on the same repository finds it, with no shared chat history between them.
- **Multi-repository projects.** An API, a mobile app and an infrastructure repository share one memory, so a lesson learned in one repository applies to the others.
- **Onboarding.** A new developer, or a new agent, reads the project map and the confirmed architecture and procedure entries instead of digging through tickets.
- **Review before trust.** Agent-written knowledge stays `proposed` until a curator confirms it, so a hypothesis never silently becomes a fact.

## 8. Comparison

Hongandi is often compared with general-purpose agent memory systems. They solve different problems:

| | **Hongandi** | **A-MEM** | **Mem0** |
|---|---|---|---|
| What it is | Memory server for a software project | Research approach to agentic memory (Zettelkasten-style notes that an LLM links and evolves) | Memory layer for AI apps and assistants (library + hosted platform) |
| Memory belongs to | A **project** (one or more repositories) shared by a team of agents and humans | An agent | A user, a session or an agent |
| Main content | Incidents, decisions, conventions, architecture, procedures, lessons | Interaction notes | Facts and preferences extracted from conversations |
| Source of truth | Markdown files (versioned, diffable); PostgreSQL is a rebuildable index | Memory store managed by the system | Vector store (and optional graph) |
| Trust model | Statuses (`proposed` → `confirmed`), sources, confidence, curator review, audit | Memory evolves automatically through the LLM | Memories added and updated automatically through the LLM |
| Access control | Per-project grants and roles, one token per agent | N/A | API keys / per-user scoping |
| Interfaces | MCP (stdio + HTTP), REST, CLI | Python library | Python/JS SDKs, REST API, MCP |
| LLM required | No (search works without any LLM; embeddings optional) | Yes | Yes |

**Other options**

- **`CLAUDE.md` / `AGENTS.md`**: good for a handful of always-on rules. Hongandi complements them with searchable, versioned knowledge loaded only when relevant (and the adapters add a short block to these files).
- **Knowledge-graph memories (e.g. Zep / Graphiti)**: strong for temporal facts about users and entities. Hongandi deliberately keeps simple typed relations and focuses on engineering knowledge.
- **Wikis and ticket trackers**: they remain the place for long-form documentation. Hongandi stores the distilled, agent-ready answer with a link back to them.

## 9. Roadmap and Contributing

### Roadmap

| Phase | Scope | Status |
|---|---|---|
| 1. Core | Data model, file storage, PostgreSQL and migrations, CRUD API/CLI, versioning and conflict detection, audit | ✅ Done |
| 2. Lexical search, MCP and integrations | Project map, exact + full-text search, project resolution, MCP server (stdio + HTTP), Multica / Claude Code / Codex adapters | ✅ Done |
| 3. Semantic search and evaluation | Embeddings pipeline, pgvector, RRF fusion, `hongandi eval` | ✅ Done |
| 4. Extraction | Ingestion, LLM extraction, deduplication, human review (`hongandi review`) | 🔜 Next |
| 5. Integrations | Omnara and other orchestrators, generic integration guide | Planned |
| 6. Production | Fine-grained permissions, `restricted` classification, backup/restore, load and isolation testing, embedded local mode (SQLite) | Planned |

### Contributing

Contributions are welcome: bug reports, tests, integrations, documentation and code. Please read [CONTRIBUTING.md](CONTRIBUTING.md). Every contributor must accept the [CLA](CLA.md) before a merge.

Run the test suite (unit and integration tests against a temporary database on the local PostgreSQL, with `-race`; semantic tests are skipped without pgvector):

```bash
make test
```

The same suite runs in GitHub Actions ([`.github/workflows/tests.yml`](.github/workflows/tests.yml)) on every push to `main` and on every pull request, together with the Docker image build.

### License

Hongandi is distributed under the [Hongandi Community License 1.0](LICENSE), based on the Apache License 2.0 with the Commons Clause. Use, modification and free redistribution are allowed. Selling Hongandi or offering it as a paid service requires a separate agreement. See [NOTICE](NOTICE).

# Team knowledge index

Read this file first. Open only the documents that match the question.

| Document | Read it when |
|---|---|
| `standards.md` | Writing or reviewing code, naming things, writing tests, writing database migrations, using a framework or library API, committing, opening PRs |
| `standards-go.md` | Questions about Go standards, or writing or reviewing Go code (repo has `go.mod`). Read with `standards.md` |
| `standards-flutter.md` | Questions about Flutter standards, or writing or reviewing Flutter code (repo has `pubspec.yaml` with a `flutter` dependency). Read with `standards.md` |
| `standards-java.md` | Questions about Java standards, or writing or reviewing Java code (repo root has `pom.xml` or `build.gradle(.kts)` with `src/main/java`). Read with `standards.md` |
| `standards-typescript.md` | Questions about TypeScript standards, or writing or reviewing TypeScript code (repo has `tsconfig.json` or `typescript` in `package.json`). Read with `standards.md` |
| `example-service.md` | You need a model of what a project knowledge page should contain (replace with your real projects) |
| `team-os.md` | Questions about how Team OS itself works: agents, hooks, rules, updates |

## How to add knowledge

1. Create one markdown file per project or topic in this folder.
2. Start a project page with frontmatter `repos: [owner/repo, ...]` listing every repo it covers, so the librarian and session start can match it to the repo you are in.
3. Add one row to the table above saying **when** to read it.
4. Add a line `Last verified: YYYY-MM-DD by <owner>` (for example `Last verified: 2026-12-03 by @lurldgbodex`) and update it whenever you re-check the page. `bin/hygiene.sh` fails a page without it and warns when it is older than the stale threshold of 90 days (`TEAM_OS_STALE_DAYS` changes it). Template pages (frontmatter `template: true`, such as `example-service.md`) are exempt.
5. Open a pull request, or run `/team-os:contribute <note>` to turn one of your personal notes into one. Merging to the main branch delivers it to everyone on their next `git pull`.

Keep facts short and checkable. Say who owns each fact.

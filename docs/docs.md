# Documentation

What each repository's Markdown holds, and the rules that keep it true.

## What goes where

| File | Holds |
| --- | --- |
| `README.md` | what the repository is, for a person: what it does, a screenshot, how to build and run it, links into `docs/`. Short and easy to scan |
| `AGENTS.md` | what an agent needs to work in the repository and cannot read from the code quickly: its layout, its invariants, its traps, how to check a change, and which document owns which subject. It links here for everything shared |
| `docs/design.md` | how the repository works: its parts, the data and the threads they run on, and why. Written from the code as it is |
| `docs/mcp.md` | an application's agent mode: its server, permission tiers and tools ([apps.md](apps.md#agent-mode)) |
| `docs/<subject>.md` | a subject too large for the design: a format, a feature, a port, a release's plan |
| `todo.md` | work not yet done, in order |
| `LICENSE`, `NOTICE`, `third-party.md` | what the law requires |

Instructions for one tool - `.github/copilot-instructions.md`, `.github/instructions`, `.github/prompts` - are not
kept: what they would say belongs in `AGENTS.md` or here, where every tool and person reads it.

## The rules

- **Every subject has one owner.** A document that needs another's subject links to it; it does not restate it.
  Duplicated detail is how two documents come to disagree, and a reader of the wrong one cannot tell.
- **What several repositories share is here**, in dd, and their documents link to it.
- **A document describes what is**, not how it came to be: no history, no change lists, no moves and renames. Releases
  and issues hold the history.
- **The source owns exact APIs**: enums, signatures and file lists are named so a reader can find them, not copied.
- **Unfinished ideas, alternatives, open questions, transcripts and rejected designs** are not documentation; a plan
  that is being carried out is, in `todo.md` or a release's own document, until it is done.
- **A subject document ends with `## Where this lives`**, naming by file and stable symbol the code that implements it.
  A file moved or renamed updates every document that names it.
- **Links between repositories are relative**, from one checkout to its sibling (`../../dd/docs/memory.md`): they
  resolve in the workspace, where the documents are read.
- **The style is plain and short**: sentences a reader can act on, a bold lead-in where a list of rules needs one, a
  table where the reader compares.

## Checking

A repository with a documentation lint (Diffractor's `tools/lint_repo.ps1`) runs it after every change to its
documents: it fails on a link that does not resolve, an anchor that is not a heading, a `src/` path that no longer
exists, and a document `AGENTS.md` does not list.

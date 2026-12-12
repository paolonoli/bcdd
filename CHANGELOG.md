# Changelog of BCDD

<!-- SPDX-License-Identifier: CC-BY-4.0 -->
*Copyright 2026 Noli Paolo. Document distributed under the [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.en) licence.*

All notable changes to BCDD (the language, `bcdd` and `bcdd-editor`) are listed here, most recent first. Each version
is a release published on GitHub; the format follows Keep a Changelog. The
Italian version of this file is [`NOVITA.md`](NOVITA.md).

## [Unreleased]

## [1.0-beta.12] - 2026-12-12

Twelfth beta of BCDD 1.0. New functions in `bcdd` and `bcdd-editor`; the language is unchanged (language version 1.0-beta).

### Additions

- **Check consistency.** “Check consistency” in `bcdd-editor` (`bcdd consistency`) asks the language model to compare the lines of a CSC or an entity with those of the CSCs and entities linked to it, and lists the pairs of lines that conflict. For each pair you choose which line holds, or that it is not a conflict. The `.csc` files are not changed; the result is kept in `NAME.csc.coerenza.json`.
- **Simplify.** “Simplify” in `bcdd-editor` (`bcdd simplify`), available after a check with no open conflicts, proposes to merge lines that state the same rule for different cases and to split lines with several guarantees. It shows where each part of the text goes; only the accepted proposals are written, in a new version, and the changed lines return to pending approval.
- **Questions kept for later.** In Complete, “Keep for later” stores a question from the language model in `NAME.csc.domande.json`. The question stays visible in the Card of the CSC or entity, even after the file has changed, and can be answered later in a new round on the current text.
- **Local language model (experimental).** `bcdd` can use a model run by `llama-server` (llama.cpp) over HTTP instead of Claude Code. The choice is made in the file `llm.conf`; `bcdd llm` shows the configuration and `bcdd llm --prova` checks that the server responds. Only “Fast” is available with a local model. Not yet tested on Windows.

### Changes

- **Complete reads the parts of an entity.** For an entity, `bcdd refine` (“Complete” in `bcdd-editor`) now sends the model the entities listed under `COMPOSED OF` as well as the boundaries, so that it does not ask what a part already says and reports the contradictions with a part. Requests for entities with large parts are longer.
- **Longer verification text.** In a line proposed by the language model, the verification text can have up to 500 characters, instead of 300.
- **The Card returns to the top.** After “Write the accepted lines” in Complete, the Card scrolls to the top, where the lines pending approval are.
- **Wording of the report.** In the `TO BE JUDGED` section the entry on details now says “consistency between the line and the line it details”: the previous English text reversed the meaning.
- **Building from source.** `bcdd` refuses to compile with Nim 2.2.10 to 2.2.12, because `bcdd rename` crashes when built with those versions; use Nim 2.4.x.

## [1.0-beta.11] - 2026-12-10

Eleventh beta of BCDD 1.0. Changes in `bcdd` and `bcdd-editor`; the language is unchanged (language version 1.0-beta), apart from a clarification in section 9.7 of the grammar.

### Changes

- **New variant.** The workbench of `bcdd-editor` has a “New variant…” button: it adds to the entity a new group of choices (with two choices) or a new choice to an existing group. Remove, Copies, Unlink and Assign in the workbench now write only the lines concerned.
- **Copy for a new design.** “Copy for a new design…” in the Folders box copies a model into a new folder to start a different design from it. The approved lines go back to pending approval, with a comment that refers to the original, and the decision register of the original gets one new line.
- **New version across several files.** “New version” can now be applied to several files at once. When an action is blocked because the line or the entity is already approved, the editor offers the new version directly.
- **Proposed lines kept whole, “Edit and accept”.** In Complete, a line proposed by the language model that is not valid is no longer cut: it is shown whole, with the reason, and you can correct it with “Edit and accept” (`bcdd` checks the corrected line before accepting it). `bcdd refine --json` returns whole fields and the corrected ones.
- **“To be judged” entries disappear once the lines are approved.** An entry of the `TO BE JUDGED` section (section 9.7 of the grammar, and the matching section of the report) is shown only while at least one of the lines it refers to is still pending approval; when all of them are approved, the entry is gone. In the editor, the entries have a help text and highlight the lines involved, and the Approve confirmation carries a sentence that says what is being approved.
- **Fix: `bcdd save` and approved lines.** `bcdd save` now refuses to remove an approved line, with the same rule and message as for editing it; use a new version instead.

The editor guide (`GUIDA_EDITOR.en.md`, and on the site), the manual and the grammar describe these changes. On the site, the manual, the grammar and the editor guide now have a text search box.

## [1.0-beta.10] - 2026-11-30

Tenth beta of BCDD 1.0. Adds code review notes to `bcdd` and `bcdd-editor`; the language is unchanged (language version 1.0-beta).

### Changes

- **Code review notes.** A program or a person that compares a `.csc` file with the code can write its findings in a notes file next to it, `NAME.csc.notes.json`. Each note refers to a line of the CSC (or to the header of a block), declares an outcome (`smentita`, `incompleta`, `non_verificabile`, `confermata`), a reason, an optional proposal and up to 10 items of evidence (file, line, cited text). The format is described in section 16 of the grammar (`GRAMMATICA_F1.en.md`). Notes are warnings only: they never change the CSC, the approvals or the maturity of an entity.
- **`bcdd notes [--strict] [--json] FILE`.** New command that checks the notes of a `.csc` file. For each item of evidence it checks that the cited text really exists in the source file, near the cited line; a note whose evidence is not found, whose line has changed since the note was written, or whose line no longer exists is reported as to review. The last line counts the outcomes (`outcome: 1 contradicted, 0 incomplete, …; 2 to review`). Exit code 1 when at least one note is to review; with `--strict`, 3 when a note is contradicted or incomplete; 2 when the notes file is there but cannot be used. `--json` gives the same result for programs.
- **Notes in `bcdd-editor`.** In the card, the lines with a note show a label with its state; a contradicted line also has a violet border. Hovering over the label shows the reason, the proposal and the cited lines of the source file; a click keeps the preview open and offers “Open the file”. A “Code review notes (N)” box lists the notes of the entity, and the Folders box shows how many notes each file has. The editor reloads by itself when the notes file changes, and never writes it.
- **Workbench scroll position.** Choosing an element of the diagram keeps the current scroll position; the view starts again from the top only when the entity or the view changes.
- **Collapsible approval box.** The “To approve” box has a “Collapse” button that reduces it to one line, and “Reopen” to bring it back.

The editor guide (`GUIDA_EDITOR.en.md`, and on the site) describes all of the above in the new section 7.

## [1.0-beta.9] - 2026-11-30

Ninth beta of BCDD 1.0. Changes to `bcdd-editor` only; the language, the grammar and `bcdd` are unchanged (language version 1.0-beta).

### Changes

- **One decision register for a model in subfolders.** When there is no register yet, “New decision” creates `WORK_REGISTER.md` in the main folder (the first one opened), not in the folder of the file being approved: the subfolders find it by looking upwards, so a model split into subfolders has one register and one numbering. The window proposes first a register that already exists in the open folders and warns that a new one would start again from D-1. Existing registers are not moved.
- **Register search limited to the project.** The search for `WORK_REGISTER.md` goes up from the folder of the file to the main folder included, never beyond. A register outside these folders is reached with a definition in the `.csc` file or with a pointer file. A register that cannot be read (over 4 MB, or not UTF-8) stops the search and is shown as an unresolved reference.
- **Approve only with a decision in the register.** The approval button is enabled only when the decision number is a row of the register. For a number that is not there, the form offers “New decision D-n”; a number already used in a `.csc` file but missing from the register must be written in the register by hand. The register is read again from disk when the button is clicked. Choosing an existing decision from the menu does not write the register, and its preview says how many lines in how many files the decision already approves.
- **Start screen.** After the folders are chosen, a start screen shows the logo, the version, the copyright and a progress bar (“N of M files”) while the files are loaded.
- **Time limit for `bcdd` commands.** Every `bcdd` command started by the editor, except Complete, has 30 seconds to answer (for example on a network folder that does not respond). After that a window offers “Retry”, which waits again for the same command, and “Stop”.
- **Files that `bcdd` cannot check are skipped.** A file that cannot be read, is not UTF-8 or is too large no longer blocks start-up: it is listed in the “Files not checked” window, marked “not checked” in the Folders box, and comes back with “Reload” once corrected.
- **Actions that write several files.** New connector between two parts, Connect, Disconnect, a new public connector, a new part, Move and Remove the entity are either carried out in full, or the files already written are put back as they were; a `.csc` file created by the action stays and the message names it.
- **A file changed outside the editor is not overwritten.** Forms and Workbench buttons write a file only if it is unchanged since the window showed it; otherwise the editor says so and shows the file as it is on disk.
- **The theme is remembered** in the editor's configuration (file `tema`), from the start screen on.

The editor guide (`GUIDA_EDITOR.en.md`, and on the site) describes all of the above.

## [1.0-beta.8] - 2026-11-29

Eighth beta of BCDD 1.0. Changes to `bcdd-editor` only; the language, the grammar and `bcdd` are unchanged (language version 1.0-beta).

### Changes

- **Connector lines that follow the header.** In a connector whose header is still to be approved, the `EVENT`, `STATE`, `CAPABILITY` and `TYPE` declarations (and `DEFINE`/`SCENARIO` without `DETAILS`) have no status of their own: they follow the header. The maturity count already counted them as to be approved, but the Card did not colour them and the “Pending approval” box did not list them, so a connector could show “1 to approve” with no visible line. Now they take the colour of the header (yellow or green, the `STATUS` line included), and the “Pending approval” box names them and points to “Approve the whole connector”. Count and colours come from the same rule.
- **Subfolders and remembered folders.** The set of open folders is remembered per main folder (the first in the list), in the editor's configuration file: opening that folder again, also with `--dir` and after other projects, restores the same set, with additions and removals. The first time a folder is opened, its subfolders that contain `.csc` files (up to four levels, hidden ones excluded) are added automatically; “Add subfolders” in the Folders box repeats the search.
- **The Card keeps the file in view.** The “Pending approval” box has a maximum height and scrolls inside, so the text of the `.csc` file stays visible; the decision of the register is chosen from a one-line drop-down menu with search by number or title (mouse and keyboard).
- **Going up to the container.** A “↑ Container” button in the Workbench bar opens the entity that contains the one shown, in the inside view, with the part pointed to; with several containers a menu lets you choose, and inside a variant the right variant is selected. The path at the top is rebuilt also when the entity was not reached from the tree, if each level has a single container.

## [1.0-beta.7] - 2026-11-29

Seventh beta of BCDD 1.0. Two changes to the drawing of `bcdd-editor`; the language, the grammar and `bcdd` are unchanged (language version 1.0-beta).

### Changes

- **Variants in the inside view.** For an entity with `VARIANT` blocks, the inside view used to draw the parts of all the variants together and to connect every part that provides a connector with every part that uses it, also across different variants: an entity with 7 variants showed 49 lines for a connector that has 7 connections, one per variant, and parts with the same name in different variants appeared as a single box. Now a row of buttons above the drawing chooses one alternative for each choice group: the Workbench shows the common parts and those of the chosen variants, with only their connections, the same ones that `bcdd check` reports for that variant. The closure state and its messages are computed on the shown combination. From the Workbench, a part inside a variant can no longer be removed, renamed, unlinked or given a different number of copies (these actions would have changed the line of another variant with the same part name); “Assign a public connector to a part” and “New connector between two parts” offer only the common parts. These changes are made in the file. “+ Part” now writes the new part among the common parts, not inside the last variant.
- **Selected connector highlighted.** As the selected entity has a blue frame, the selected connector is now highlighted in blue on the Workbench: lines, labels, dots and port names, in the inside and the outside view; the lines of the other connectors are dimmed.

## [1.0-beta.6] - 2026-11-29

Sixth beta of BCDD 1.0. The grammar gains one short form and one clearer error (the language version stays 1.0-beta); `bcdd-editor` gains a decision register and part renaming; a package for 64-bit ARM Linux is added.

### Changes

- **Multiplicity `[n]`.** A part can be written `speaker : Speaker [4]`, equivalent to `[4 .. 4]` in every respect (closure, compositions, report, JSON). A malformed multiplicity (`[4 ..]`, `[a]`, `[]`, `[0]`, `[1 .. *]`…) now gives error E19 with the text found and the correct forms, instead of an unrecognised line where the part silently disappeared. `bcdd-editor` writes `[n]` when the minimum and the maximum are equal.
- **Decision register in `bcdd-editor`.** The Approve form offers a menu of the decisions in the project's `WORK_REGISTER.md` (number and short title, with search), or a “New decision” window with six fields (number, date, who decides, what is approved, why, status), prefilled where possible: the editor writes the row in the register and then approves. Without a register it creates one next to the `.csc` file, in the language of the editor.
- **Register pointer.** A `WORK_REGISTER.md` can contain only the line `[Decision register]: path.md` and point to the official register in another folder (relative, absolute, or on Windows a network path). The editor can write the pointer for you (“The register is in another folder…”).
- **Renaming parts with the entity.** When an entity is renamed, the editor proposes to rename also the parts named after it with a lower-case initial (`measuringSpeaker : MeasuringSpeaker` → `exciterSpeaker`), all selected; `bcdd rename` is unchanged.
- **Coloured maturity signs:** grey (empty), yellow (draft), half green and half yellow (partly approved), green (approved).
- **Version** in the window title of the editor and in `bcdd --version` (`-V`).

## [1.0-beta.5] - 2026-11-29

Fifth beta of BCDD 1.0. The language and the grammar are unchanged (version 1.0-beta); this release adds a maturity indicator to `bcdd-editor` and fixes two layout problems.

### Changes

- **Maturity indicator.** Every connector and entity shows how far its contract has come: ○ empty (only the header and the purpose), ◔ draft (contract lines, none approved), ◑ partly approved, ● approved. The sign follows the name in the tree (also for unused connectors), in the part boxes and on the connector names of the Workbench; the Card shows a summary with the number of approved lines, lines pending approval and unrecognised lines, and of formal and verbal guarantees and assumptions. It is computed from what `bcdd check` reports: for an entity only its guarantees count, not its connectors and parts.
- **Long list entries wrap.** In forms with a list (public connectors, "Put inside", "Move to", "Connect to", folders, rename) an entry that needs two lines now grows in height instead of overlapping the next one.
- **Scroll position kept.** After each choice in the review of Complete (Accept, Discard, Skip…) the Card, the Workbench and the tree keep their scroll position instead of jumping back to the top.
- **Wording:** "Workbench" in the English tooltip of Move earlier / Move later.

## [1.0-beta.4] - 2026-11-28

Fourth beta of BCDD 1.0. The language and the grammar are unchanged (version 1.0-beta); this release adds editing features to `bcdd-editor` and makes `bcdd refine` more tolerant of the model's answer.

### Changes

- **Part copies in the editor.** The multiplicity of a part (`part : Entity [m .. n]`) can be written when the part is added (fields "Copies: from … to …") and changed or removed later with "Copies of the part…".
- **One public connector, several parts.** "Assign a public connector to a part" now also offers connectors already assigned, towards the parts that do not have them yet; one wire is drawn for each part.
- **Reordering parts on the Bench.** "Move earlier" and "Move later" swap a part with the previous or the next one in the file (within the same `VARIANT` segment); the Bench follows the new order. The order of the parts does not change the meaning.
- **`bcdd refine`.** In the model's answer, a missing list key (`domande`, `proposte`, `nuove_csc`, `sostituzioni`, `interfaccia`) counts as an empty list instead of making the whole answer unreadable; `formato` is still required.
- **Message wording** reviewed in Italian and English.

## [1.0-beta.3] - 2026-11-28

Third beta of BCDD 1.0. The language and the grammar are unchanged (version 1.0-beta); this release adds a user guide and new features to `bcdd-editor`, and a command to `bcdd`.

### Changes

- **`bcdd-editor` user guide**, in English and Italian, with screenshots: <https://bcdd.nolisoft.it/en/editor-guide/> (sources `GUIDA_EDITOR.en.md` and `GUIDA_EDITOR.md` in the repository).
- **References in the editor.** Internal references (a name declared in the folders, in a string or in a comment, is a link to its block) and external references (links to sections of Markdown documents and to decisions, shown in a preview); unresolved references are counted and never block saving or approval.
- **First free decision number.** When approving, the editor shows the first free `D-nnn` number: one more than the highest number in the project's decision register and in the `RATIFIED BY` lines of the open folders.
- **Rename in the editor.** The Rename command renames connectors, entities, parts and ids: a preview first, then the writing; an interrupted rename can be restored.
- **`bcdd rename`.** Renames a name in all the CSC files of the folders, with a preview (`--dry-run`) and the same `check --strict` outcome required before and after.
- **Clearer messages** in the editor and in `bcdd`, in Italian and English.

## [1.0-beta.2] - 2026-11-26

Second beta of BCDD 1.0. The language and the grammar are unchanged (version 1.0-beta); this release changes `bcdd-editor` and adds documents to the repository.

### Changes

- **`bcdd-editor` works on several folders.** Started without `--dir`, it opens the system folder dialog (on Windows the Explorer-style dialog, with network paths, an address bar for typed paths and multiple selection; on Linux the GTK dialog, also with typed paths and multiple selection). Folders can be added and removed from the window, the set is remembered, and `--dir` can be repeated on the command line. Files are listed by folder, every folder is passed to `bcdd` with `--dir`, and a new file is created in the selected folder.
- **Manual at the root of the repository**, in English (`MANUALE_BCDD.en.md`) and Italian (`MANUALE_BCDD.md`), next to the grammar.
- **Claude Code subagent profiles** in `claude-code/agents/`: `bcdd-csc-author` writes CSC files and checks them with `bcdd`; `bcdd-csc-reviewer` reviews them for what `bcdd check` cannot see, without changing them. CC BY 4.0.
- **`CITATION.cff`** for citing BCDD.

`bcdd` itself is unchanged.

## [1.0-beta] - 2026-11-26

First public release of BCDD (Behavioural Contract-Driven Design), a language for writing the behaviour of a system as contracts: one *capability state contract* (CSC) per file.

This is a **beta**: the language and the programs work, but they have not yet been tried enough on real cases. Testers are welcome: see [Discussions](https://github.com/paolonoli/bcdd/discussions) and [`CONTRIBUTING.md`](https://github.com/paolonoli/bcdd/blob/main/CONTRIBUTING.md).

### Contents

- `bcdd`, the command-line tool: `new`, `check`, `refine`, `ratify`.
- `bcdd-editor`, a window for editing CSC files around `bcdd`. Started without `--dir` (for example with a double click), it asks for the folder containing the CSC files and remembers it.
- The manual and the grammar, in English and Italian, under `doc/`.

Messages of `bcdd` are in English by default, in Italian with `--lang it` or `BCDD_LANG=it`. `bcdd-editor` without these settings follows the language of the system.

[Unreleased]: https://github.com/paolonoli/bcdd/compare/v1.0-beta.11...HEAD
[1.0-beta.11]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.11
[1.0-beta.10]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.10
[1.0-beta.9]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.9
[1.0-beta.8]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.8
[1.0-beta.7]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.7
[1.0-beta.6]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.6
[1.0-beta.5]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.5
[1.0-beta.4]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.4
[1.0-beta.3]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.3
[1.0-beta.2]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta.2
[1.0-beta]: https://github.com/paolonoli/bcdd/releases/tag/v1.0-beta

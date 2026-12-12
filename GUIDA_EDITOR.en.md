# The bcdd-editor guide

<!-- SPDX-License-Identifier: CC-BY-4.0 -->

`bcdd-editor` is the window for writing BCDD files without composing the lines of the grammar by hand: entities and
connectors are built on the Workbench (section 2), lines are composed with forms, and every write takes place through
`bcdd`, which checks the file immediately afterwards. This guide describes the use of the window; the language is in the manual.

The example in the screenshots is the staircase light of chapter 13 of the manual: the entities `LuceScale`, `Pulsante` and
`Lampada` and the connectors `Pressione`, `Luce`, `Comando` and `Alimentazione`, one per file, in the same folder.
Next to the `.csc` files there are a requirements document (`IMPIANTO.md`) and a decision register
(`WORK_REGISTER.md`), used in the sections on references and on approval.

*Copyright 2026 Noli Paolo. Document distributed under the Creative Commons Attribution 4.0 International licence ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.en)).*

---

## 1. Start and folders

Installation is described on the “Download” page of the site. `bcdd-editor` looks for `bcdd` in the same folder as
the editor: the two executables must be kept together.

A working folder contains one `.csc` file for each entity and for each connector. The editor is started in one of
these ways:

```
bcdd-editor
bcdd-editor --dir FOLDER
bcdd-editor --dir FOLDER --dir OTHER LuceScale
bcdd-editor --lang it --dir FOLDER
```

- Without `--dir` the system folder chooser opens, “Choose one or more folders with the CSC files”, which starts from
  the last folder used and allows multiple selection. On Linux the path is typed by hand with Ctrl+L; on Windows
  network paths can also be typed in the address bar. “Cancel” closes the program without messages.
- `--dir` is repeated to open several folders together; the same folder twice is incorrect usage.
- The name of an entity at the end of the command, if present, opens that entity; without a name the Workbench shows
  the entities of the folder.
- `--lang it` or `--lang en` chooses the language (section 10).

After the folders are chosen, while the files are loading, the start screen appears: the logo, the name and the version
of the program, a progress bar with the number of files loaded (for example “12 of 30 files”), the copyright and the
licences. The screen disappears when the window shows the entities.

The set of open folders is managed with the “Folders” button, at the top of the Entities area (section 2). The
pane that opens lists the `.csc` files of each folder; the highlighted folder is the one where new files are created, and it is changed by
clicking the folder or one of its files. “Add folder…” reopens the folder chooser; “Remove folder” removes the
highlighted folder from the list, without touching its files. At least one folder must remain. The editor remembers
the set and offers it at the next start.

The editor remembers the set per main folder, that is the first one in the list, and saves it in its own configuration
file, never in the project folder. When that folder is opened again, with or without `--dir`, even after opening other
projects, the same set is restored, with the additions and removals made. If several `--dir` options are given, the set is
the one written and is remembered for the first folder. The first time a main folder is opened, the editor automatically
adds its subfolders that contain at least one `.csc` file (up to four levels, hidden ones excluded) and says so in a short
note. “Add subfolders” repeats the search and adds the new ones, which is useful if further subfolders have been created
in the meantime.

**Copy for a new design.** The button “Copy for a new design…”, below “Add folder…” and “Add subfolders”, copies the open
folders into a new folder, so that a design can be reviewed without touching the approved one. The form asks for “Where” (the
folder in which the copy is created; proposed: the one that contains the main folder; “Choose…” opens the chooser window), the
folder name (proposed: the name of the main folder, `-` and today's date), “Reason for the copy” (a one-line sentence of at
most 200 characters) and, if there is a decision register, “Who decides”. The preview says how many files are copied and how
many approved lines return to pending approval.

In the copy every approved line (headers and guarantees of every type of block) returns to `STATUS HYPOTHESIS`. Above the
block header, a comment says which file and version the copy comes from, with which decision and why, and with which
decisions the lines were approved. The `VERSION` numbers do not change and the rest of each file stays the same, byte for byte.

Only the `.csc` files of the open folders and their notes `NAME.csc.notes.json` are copied. `.prima`, `.giro`, `.dialogo`,
the documents and the subfolders that are not open are not copied; the files that `bcdd` does not read are listed in the
final message. The main folder becomes the destination; an open folder below it gets the same path below the destination; a
folder outside the main folder becomes a subfolder with its own name. The copy cannot be inside an open folder and the name
must not already exist.

There is a single decision register, the original one: in the copy a pointer file `WORK_REGISTER.md` indicates it, and at the
end of the original register the editor adds the decision row of the copy, without changing any other row. Without a
register, there is no row and no pointer.

The copy is all or nothing. The editor writes in a working folder `.NAME.bcdd-copia` and, at the end, renames it; if
anything fails, it removes the working folder and nothing remains in the destination. The decision row, if already written,
remains in the register and the message says so.

At the end “Open the copy” replaces the open folders with the copied ones (the destination as the main folder), while “Stay
here” leaves the set as it was; the original stays on disk and is reopened with the Folders pane or with `--dir`. The command
is disabled with an unsaved change, with Complete open and with an interrupted rename. The copy is not part of “Undo the last
action”: an unwanted copy is deleted by hand.

If two folders contain a file with the same name, the one in the folder that comes first in the list is used, as
`bcdd` does when it looks for cited files; the other one is not opened and a warning bar reports it. A new file cannot have a name
already used in one of the folders.

![The Folders pane open above the entity tree, which stays covered: the note on the single folder, the example folder with its path, the list of its .csc files and the “Add folder…” and “Remove folder” buttons](immagini/editor-01-cartelle-en.png)

## 2. The window

The window has a bar at the top and four areas.

- **Top bar**: the name of the program (“BCDD editor”), the path of the chosen entity (folder, entity and any
  parts; a click on an element other than the last one goes back there), the “Reload” button, the two views of the Workbench
  (“Outside view” and “Inside view”), the language choice (“English”, “Italiano”) and the theme switch.
- **Entities** (on the left): the entity tree. At the top appear, in alphabetical order, the entities that are not a
  part of another one. Under a composed entity appear its parts. The **part name** is the name under which a part appears
  in the entity that contains it, for example `pulsante` in the line `pulsante : Pulsante`; in the tree a part is
  shown as “part name — Entity”, for example “piano1 — Pulsante” for the line `piano1 : Pulsante`. If the two names
  differ only in capitalisation, the entity name alone appears, as for `Pulsante` and `Lampada` in the example.
  The search field (“Search for an entity or a part”) filters by entity or part name. The colour of the indicator next to the name shows the closure
  status (section 3). The “‹ Entities” button hides the tree and “› Entities” shows it again. The “+ Profile” button
  creates the file of an extension profile (chapter 27).
- **Workbench** (in the centre): the drawing of the chosen entity and the buttons that build it (section 3).
- **Card** (on the right): the text of the file of the chosen entity or connector, with the buttons that write
  it (section 4). Lines pending approval are yellow, approved lines green, errors red; the legend is at the bottom of
  the Card.
- **Status** (at the bottom): the closure status of the chosen entity, the problems found by `bcdd check` and the time
  of the last reading.

The dividers between the areas are dragged to change their width. A click on a box or on a connector of the Workbench
opens its Card.

The editor reads the `.csc` files again when the window becomes active, if they have changed on disk. “Reload” always reads
the folders again and rechecks; with an unsaved change it asks for confirmation (“Reload and discard the change” or
“Cancel and keep the change”).

![The window with the entity LuceScale in the inside view: the entity tree on the left, the Workbench with the two parts in the centre, the Card with the text of LuceScale on the right, the status “Closed” at the bottom](immagini/editor-02-finestra-en.png)

## 3. Entities and connectors on the Workbench

The Workbench shows the chosen entity in two views. In the **outside view** the entity is a black box with its public
connectors (those that the entity shows to the outside): the filled dot marks a connector that the entity provides, the semicircle one that it uses. In the
**inside view** the parts appear, with the solid lines of the connections between two parts and the dashed lines of
the public connectors assigned to a part. A connector without a connection is a red circle. The meaning of entity,
part and closure is in chapters 12 and 13.

When the drawing is larger than the Workbench area, it is scrolled with the scroll bars. Choosing an element (a part, a line,
a connector) keeps the scroll position of the Workbench; changing entity or view (“Outside view”, “Inside view”) makes the new
drawing start from the top.

The chosen connector, in the tree or on the Workbench, is highlighted in blue: lines, labels and dots. The lines of the
other connectors are dimmed.

The “↑ Container” button in the Workbench bar goes to the entity that contains the one shown: the Workbench opens the
container in the inside view and points to the part it came from. If the entity was reached from the tree, the button
goes up one level along that path; otherwise it looks for the containers among all the entities of the open folders. If
there is more than one, a “Container — part” menu appears; for an entity that is not a part of any other (top level) the
button is disabled. If the part is in a variant, the Workbench selects that variant. The path at
the top stays clickable even when the entity is reached without going through the tree, provided that each level has a
single container. Navigation writes no file.

If the entity has variants (chapter 20), a row of buttons for each choice group appears above the drawing of the
inside view. The Workbench shows the common parts and those of the current choices, with only the connections of that
combination. For the parts inside a variant, the actions write the line of that part and no other, even when the same name appears in other choices. “Remove the part …”, “Copies of the part…”, “Disconnect …”, “Assign a public connector to a part” and “New connector between two parts” therefore also apply to the parts of the choice shown. “Remove the part …” refuses to remove the only line of a choice, which would be left empty: so that the part can be missing from a choice, give the part the copy range [0 .. 1]. “Rename the part…”, “Move to…” and “Remove the entity…” stay disabled or refuse the action for the parts inside a variant: these changes are made by hand in the file.

“New variant…” (inside view, next to “+ Part”) adds to the entity a segment `VARIANT group = choice`. The form has two modes. With “New group” (the starting mode if the entity has no variants) the name of the group and two choices are given, each with one part (name and entity, existing or new, and the optional copies): two choices together, because a group with only one choice is an error. With “New choice in an existing group” (the starting mode if the entity has variants) the group, the name of the choice and one part are given; the part name offers those of the other choices of the group. A choice cannot be empty: it always has at least one part. The form does not write `OFFERS`, `USES`, guarantees or stories in the segment; they are added afterwards with the Card or by hand. A new group goes at the end of the entity, before `END`; the parts and lines the entity already has remain common to all choices. A new choice goes at the end of its group. The name of a part cannot be that of a common part or of another group; it can be that of a part of another choice of the same group. An entity with a malformed `VARIANT` line is not modified from here. After the write, the selector shows the new choice.

Each Workbench button, except “Divide into parts”, writes through `bcdd save` (or creates a connector with
`bcdd new`) and changes only the lines needed:

| Button | What it asks for | What it writes |
|---|---|---|
| “+ New entity” | name and purpose in one sentence | the file `NAME.csc` with `ENTITY`, `PURPOSE` and `END` |
| “+ Public connector” | the connector, chosen from the list of the folder or with a new name, and the side (“Provides or uses”) | the `OFFERS` or `USES` line in the entity; the file of the connector, if missing |
| “Connect to…” (outside view) | the other entity and the connector | the missing lines: an `OFFERS` line in one entity and a `USES` line in the other |
| “Divide into parts” | nothing | opens the inside view |
| “+ Part” (inside view) | name of the part and entity, existing or new | `COMPOSED OF`, if missing, and the line `name : Entity` |
| “New variant…” (inside view) | new group (name of the group, two choices, one part for each choice) or new choice in an existing group (group, choice, one part); the copies (optional) | the lines `VARIANT group = choice` and `part : Entity` for each choice, before `END` (new group) or at the end of the group (new choice); a new entity with `bcdd new` |
| “Assign a public connector to a part” | the connector and the part | in the file of the entity of the part, the same `OFFERS` or `USES` line as the entity |
| “New connector between two parts” | name, who provides and who uses | `OFFERS` in one part and `USES` in the other; the file of the connector, if missing |

In the list of “+ Public connector” each connector of the folder shows who provides it and who uses it; when a
connector is chosen, the form proposes the missing side.

A click on a line, on a part or on a connector on the border of the entity selects it and adds to the Workbench actions the
button that removes it (“Disconnect …”, “Remove the part …”, “Remove …”); when the Workbench bar has no room, the
button is in the “More…” menu. These actions ask for confirmation with a sentence and remove only lines: the file of
the connector and that of the entity of the part remain. “Undo the last action” rewrites the files as they were
before the last action, while the window stays open; if a file has meanwhile changed outside the editor, it does not write and says so.

Some actions write more than one file:

- “New connector between two parts”;
- “Connect to…”, when it adds two lines;
- “Disconnect …”, on a connector between two parts;
- “+ Public connector”, with a new connector;
- “+ Part”, with a new entity;
- “New variant…”, with a new entity;
- “Move to…”;
- “Remove the entity…”.

These actions are either carried out in full, or the files already written are put back as they were; if a write
fails, the message reports it. A `.csc` file created by the action is not removed, and the message names it. After an
action that failed, “Undo the last action” undoes the last action that succeeded before it, not the failed action.

Parts can also be managed from the tree: dragging an entity onto another one puts it inside as a part; in the Card of
an entity there are “Put inside…”, “Move to…” and “Move to top level…” (the last one brings it back to the top level).

Three actions remove a file, always with confirmation and through `bcdd save`, which leaves the `.prima` file next to
it (section 10):

- “Remove the entity…”, in the Card of an entity: it lists the parts in which the entity is used, removes them together
  with the file of the entity and leaves the connectors;
- “Remove the connector…”, in the Card of a connector that no entity provides or uses (in the tree, in the group
  “Unused connectors”): it removes the file of the connector;
- “Remove the profile…”, in the Card of a profile that no file imports: it removes the file of the profile.

A file with approved lines cannot be removed, and a part cannot be removed from an entity with approved lines. When an
action (“Remove the entity…”, “Remove the connector…”, “Move to…”, “Move out…”, the order of the parts) is refused because of approved lines,
the message lists all the files that block it, not only the first, and carries the button “New version of these N files…” (with a
single file, “New version of FILE…”), which opens the “New version” form (section 8). The three actions that remove a file
are part of “Undo the last action”.

The status of an entity, at the bottom and in the indicator of the tree, is one of these: “Without parts”, “Closed” (the
connectors of the parts left without a connection are exactly the public connectors), “Not closed” (with the list of
what is missing), “Missing part” (a part cannot be found in the open folders).

![The form “Public connector of Pulsante” open above the Workbench, with the list of the connectors of the folder and, for each one, who provides it and who uses it](immagini/editor-03-connettore-pubblico-en.png)

## 4. Writing in the Card

In the Card the grammar is not written: the fields of a form are filled in and the editor composes the lines. The
buttons are:

- “Change the purpose” and “+ Guarantee”, for entities and connectors;
- “+ Assumption”, “+ Event” and “+ State”, only for connectors (assumptions, events and states are not written in an
  entity);
- “+ Concrete forms” and “+ Verification plan”, only for connectors (chapters 25 and 26).

The form of a guarantee asks for “What it guarantees”, “How it is checked” (“by someone's judgement”, “by looking at
something” or “written as a formula”) and “Who judges it, or what is looked at”. The identifier is chosen by the
editor, with the prefix of the guarantees already present and the first free number (for example, `c2` comes after
`c1`). Each field reports what the grammar does not allow, for example quotation marks inside a sentence, and as long
as a field is not valid “Save” does not write. “What it promises” (or “What is assumed”) and “Who judges it” are multi-line boxes, as
tall as the text up to a maximum and then with a scroll bar; Enter does not start a new line, because in the file the sentence is on a
single line. The sentence may have at most 1000 characters and the check 500; if the starting text is already longer, the limit is its
length, so that a long line can always be corrected without making it longer, and the error message states the limit in force.

A click on a yellow line opens its form already filled in, with “Save”, “Remove” and “Cancel”; for guarantees and
assumptions also “Approve” (section 8) and “Rename the identifier…” (section 9). The lines that no form handles (the
header, `COMPOSED OF`, formulas, comments, unrecognised lines) open a text box with the text as it is in the file:
“Write” replaces only those lines; if the text box is empty, the lines are removed. The `OFFERS` and `USES` lines are changed from the Workbench. In the
text box a text with errors is written anyway, and the lines turn red with the message of `bcdd` (section 5).

An approved line opens neither a form nor a text box: it is a contract. To change it, a new version is prepared with
“New version” (section 8).

The forms of the Card and the Workbench buttons write a file only if it is still as it was when the window showed it.
If another program has changed it in the meantime, the editor does not write it and says so (“NAME changed after you read
it: look at it as it is now and try again”): the Card shows the file as it is on disk, the open form closes and the
values entered are lost. The text box performs the same check.

“Complete (asks the language model)” asks a language model what the chosen entity or connector is missing,
through `bcdd refine` (chapter 8). “Fast” and “Accurate” choose the model. The questions are answered, the proposals are accepted or
discarded (“Accept”, “Discard”) and only “Write the accepted lines” writes: the new lines remain pending approval.
A session of Complete, from the first question to the writing of the lines, is called a **round**. Complete does not
start if the file has errors, and it requires Claude Code or a local language model, as described on the “Download” page.

To answer a question at another time, use “Keep for later”. The Card then shows the “Questions kept for later” panel, even if the
file has changed in the meantime: in that case the panel warns that the question may no longer apply. “Answer” opens the answer box
and “Ask the language model with these answers” starts a new round on the current text; “Discard” deletes the question, which
cannot be recovered.

“Check consistency (asks the language model)”, next to “Complete”, asks a language model to compare the lines of the chosen
CSC or entity with those of the CSCs and entities it cites or is cited by, in all the open folders, and to report the conflicts
(`bcdd consistency`). It uses the same “Fast” or “Accurate” as Complete, may take a few minutes and is interrupted with “Stop”. It does
not start if the file has errors; while it works, Complete is disabled. The result is in the “Consistency” panel of the Card: for each
conflict, the question, the reason and the two lines in full, with the CSC or entity and the file. “This line holds” records the choice and offers
“Correct…” for the other line: if it is pending approval the form of the line opens, if it is approved “New version” opens, already
filled in. “Not a conflict” moves the pair to “Excluded”, from where “Reopen” puts it back among the open ones. Finding no conflicts
does not prove that there are none. The result stays in the file `NAME.csc.coerenza.json`; if after the check the text of a compared
CSC or entity changes, the panel says “Run it again” and the check has to be repeated.

The cards keep the order of the result: deciding does not move them, only the “changed” ones go to the bottom. In the Card of a CSC or
entity that has no check of its own the “Consistency” panel is still shown, if the check of another CSC or entity found conflicts that
concern it: it shows only the group “Conflicts found while checking other CSCs or entities”, with a “Back to the conflicts of…” button
for each CSC or entity checked, which returns to its Card on the panel; the “Conflicts” counter counts them. If the line to correct
loses in several decided conflicts, “Correct…” writes one sentence with all the lines that hold and, once the new version is written,
opens the form of the line at once, with the full texts of those lines above it; if the line is already pending approval the form opens
directly, and cancelling the new version opens nothing. Approving a line that loses in a decided conflict, alone or with others, is
possible: the confirmation warns that the line still conflicts with the lines that hold and that the text has not changed since the
choice, and does not block.
While a form, “New version” or an approval is open in the Card, the “Consistency” and “Simplify” panels are reduced to the title, the
counter and a “Show” button (and “Back to the conflicts of…” stays), so that the form stays at the top even when the results arrive
late; “Show” opens them again, and when the form is closed they come back in full. Lines of the same CSC or entity are written together:
“g2 and g3 of Termostato”.

“Simplify (asks the language model)”, next to “Check consistency”, proposes **merging** lines that state the same rule for different
cases and **splitting** a line with several independent guarantees (`bcdd simplify`). It applies to the lines of a CSC or an entity
written in words, at most six proposals at a time. It is disabled, with the reason written under the button, if there is no check
(“Press ‘Check consistency’ first”), if the text has changed since the check, if open conflicts remain (also decided but not corrected)
or if a linked CSC or entity has errors. It uses the same “Fast” or “Accurate”, is interrupted with “Stop”, and while it works the other buttons
are disabled. Each proposal is a card: the starting lines and the result, in full and side by side; the table “Where each part of the
text goes”, with the parts removed because they repeat another one and, highlighted, those whose text is different; the lines that cite
an identifier that disappears. `bcdd` checks that every part has a declared destination, not that the new text says the same thing:
that is the person's judgement. **No proposal is accepted by default**: “Accept” and “Discard” for each one, then the sentence, the
version number and “Write the new version”, enabled with at least one proposal accepted. An invalid proposal shows its reason and cannot
be accepted. The changed lines return to pending approval; “Undo the last action” puts the file back as it was. “Write nothing” closes without writing. The
proposals not yet written stay in the file `NAME.csc.semplifica`: when the folder is reopened, the Card says there are proposals not yet
written and offers “Resume” and “Close”. If the file has changed since the proposals, `bcdd` writes nothing and the check has to be run again.

In the “Consistency” panel, the conflicts that share a line are shown together, under a heading with that line, its CSC or entity and the number
of conflicts; the largest groups come first and the other conflicts stay at the bottom, without a heading. This is only a presentation:
nothing changes in the file.

**Proposed lines in full and “Edit and accept”.** Every proposed line shows the sentence, the way it is checked and the text of the
check in full, wrapped where necessary, with no words cut. When `bcdd` discards a line because the sentence or the text of the
check breaks a limit (empty, containing double quotation marks, on more than one line, too long), the reason is shown above the
line, the field that exceeds the limit has a red border, and the count appears below it (“612 characters, at most 500”). “Edit and
accept” opens, inside the panel, the form of the guarantee or of the assumption already filled in with the proposal. The short name and
the line that is being detailed are written above the fields and cannot be changed. While the text is being typed, the form checks what
`bcdd` will check: a sentence that is not empty, at most 1000 characters, without double quotation marks and on one line; a text of the
check of at most 500 characters. “Accept this line” is enabled only when the checks pass; “Cancel” puts the proposal back as it was. The
edited line shows the lines as they will become and the note “edited”, and it can be reopened or discarded. “Edit and accept” is also
available on valid proposals and on replacements. The type, the short name and the line that is being detailed remain those of the
proposal. “Write the accepted lines” sends `bcdd` the accepted lines and the edited ones, and `bcdd` performs all the checks again. If an
edited line does not pass, nothing is written, the round stays open and the form of that line reopens with the message from `bcdd`.

![The form “New guarantee of Comando” in the Card, filled in: the sentence of the guarantee, the way it is checked (“by looking at something”) and what is looked at](immagini/editor-04-promessa-en.png)

## 5. The bcdd check

The check has no button: the editor runs `bcdd check --json` on every `.csc` file of the open folders, on opening,
after every write and at every “Reload”. It passes all the folders to `bcdd`, in the order of the “Folders” list.
The result appears in three places:

- in the Card, the line that contains an error is red and the message of `bcdd` is under the line;
- in the Status area, the list of the problems of the entity or of the connector;
- in the tree, the colour of the indicator.

The messages are those of `bcdd`, without the error codes. An error does not prevent writing or continuing the work;
it prevents approval (section 8) and the use of “Complete”. “Closed” and the absence of errors hold only for what `bcdd check` checks: when the
file contains formulas on scenarios (`SCENARIO`), which `bcdd check` does not evaluate, the status says “No errors; formulas not
evaluated” and the section “Checks that bcdd does not execute” lists the lines concerned. The checks of `bcdd check` are
listed in appendix B.

**Files not checked.** If `bcdd` cannot check a file (for example because it cannot be read, is not encoded in UTF-8
or is too large), the editor skips it and continues with the others. When loading has finished, the “Files not
checked” window lists the skipped files, each with its folder and the first line of the error, and has a “Close”
button. A skipped file stays out of the model: it does not appear in the tree or on the Workbench, and the editor does
not write it. In the “Folders” pane it stays in the list of its folder with the note “not checked”, and the error
appears when the pointer hovers over it. After the file has been corrected, “Reload” brings it back into the model.
The window appears again only if there is a new file among the skipped files.

**Time limit.** Every `bcdd` command launched by the editor has 30 seconds to respond. The exception is “Complete”,
which has its own time limit for the response of the language model (120 seconds by default). The typical case is a
network folder that does not respond. When the time runs out, the window “bcdd is not responding” appears, which names
the command and offers two buttons. “Retry” waits another 30 seconds for the same command, without launching it again,
and when the time runs out the window appears again. “Stop” stops the command. During start-up, “Stop” closes the
editor. Once the editor is running, the action is not completed; if the action writes more than one file, the files
already written are put back as they were (section 3); finally the editor reads the folders again.

**To be judged.** The panel “To be judged (N)” lists what `bcdd check` cannot establish by itself and leaves to the judgement of a
person; the items are not errors and do not prevent approval. For a detail written in words, the item says, for example, “g1a details g1,
but one of the two is written only in words, so `bcdd` cannot compare them”, and below it explains what to do: read the two lines, check
that the line that details says the same thing as the other one, more precisely, without contradicting it and without adding anything
new, and then approve the two lines. The approval counts as the judgement: when all the lines of the item are approved, the item
disappears, and with it the panel if no other items remain. A click on the item highlights in the text of the file the two lines, the
one that details and the one that is detailed. The items of the extensions of a profile have the same form and disappear when the
profile is approved.

To see the same report in a terminal, the command is run from the folder of the file:

```
bcdd check --dir . LuceScale.csc
```

The image shows the staircase light after “Disconnect Alimentazione from lampada” (a click on the dashed line of
`Alimentazione`, then the item in the “More…” menu of the Workbench): `LuceScale` declares that it
uses `Alimentazione`, but none of its parts uses it any more. The entity is “Not closed”, the connector, still selected, is a red circle, and
“Undo the last action” restores the file.

![The inside view of LuceScale after the disconnection: the connector Alimentazione as a red circle on the border, with the blue selection ring, its Card on the right and, in the Status area, “Not closed” with the message that the public connector Alimentazione is not assigned to any part](immagini/editor-05-non-chiusa-en.png)

## 6. References

In the free texts of the Card (the strings of `PURPOSE`, `VERBAL` and `VERIFY` and the `--` comments) the editor
recognises three kinds of reference. A reference is underlined with a dotted line: when the pointer hovers over it, a
preview shows its content, and a click keeps it open.

**Internal references.** A word equal to the name of a guarantee, an assumption, a connector, an entity, a type or an
event declared in the open folders is a reference. The preview shows the declaration; a click goes to its line.
The comparison is exact on the whole word, capitalisation included: in the comment of `LuceScale` the word `Comando`
leads to the connector `Comando`.

**References to external documents.** A label in square brackets, defined in a comment of the same file, leads to a
Markdown document or to a web address:

```
-- [REQ-2]: IMPIANTO.md#REQ-2
...
  -- la2 comes from requirement [REQ-2] of the installation.
```

- The definition occupies a comment line on its own and holds for the whole `.csc` file. The destination is a path
  relative to the folder of the file, with `/` as separator, to a `.md` file, with or without `#ID`; or an `http://` or
  `https://` address.
- The target point `#ID` is found through an anchor `<a id="ID"></a>` in the document or, when there are no anchors,
  through the block that begins with `**ID**`. The preview shows that block (at most 40 lines), with the “Open the
  file” button, which opens the file with the default application of the system; for a web address, “Open in the
  browser”.
- The inline form `[testo](IMPIANTO.md#REQ-2)` is also allowed.
- An unresolved reference (missing file, missing or repeated target point, invalid destination, label without a definition
  or defined twice, decision missing from the register) is underlined with a wavy line and
  the preview gives the reason. The counter “unresolved references: N”, under the name in the Card, leads to the first
  one. An unresolved reference blocks nothing.

The Markdown documents are read when the folders are opened and at every “Reload”, read-only: after a change to
`IMPIANTO.md` a “Reload” is needed.

**Decisions.** `D-` followed by a number (for example `D-1` in `STATUS RATIFIED BY D-1`) is a reference to the
decision register, and the preview shows its row. The register is the file given by the definition
`-- [Registro delle decisioni]: percorso.md` in the `.csc` file (the English form `[Decision register]:` is also
valid). Without a definition, the register is the first `WORK_REGISTER.md` with decision rows found by searching from
the folder of the file. The search starts from the folder of the file and goes up to the main folder, which is
included, and never beyond. The main folder is the first one in the “Folders” list (section 1). For a file in an open
folder outside the main folder only that folder is examined. A register outside these folders is indicated through
the definition in the `.csc` file or through a pointer file. A `WORK_REGISTER.md` without decision rows and without a
pointer is skipped. A `WORK_REGISTER.md` that cannot be read (over 4 MB, not encoded in UTF-8) stops the search; the
unresolved reference gives the reason. A decision row begins with `| D-` and a number:

```
| D-1 | 2026-11-28 | CSC Pressione 0.1 approved: whoever presses holds the button down for at least a tenth of a second |
```

Below the register row the preview says where the decision is used, with the sentence “approves N lines in M files of
the open folders”. One file per line follows, with the name of the block and the identifiers of the lines approved
with that decision (`header` for the header of a block). If no line uses the decision, “no line in the open folders
cites D-n” appears.

**Pointer files.** A project can keep the register in another folder. A pointer file is a `WORK_REGISTER.md` without
decisions, usually in the folder of the `.csc` files, that states where the register is with a line such as
`[Decision register]: ../docs/WORK_REGISTER.md` (the Italian form `[Registro delle decisioni]:` is also valid). The
destination is a `.md` file with decision rows. It is given with a path relative to the folder of the pointer or with
an absolute path. It cannot itself be a pointer. A wrong pointer is an unresolved reference, and the search does not
continue towards a register higher up. The preview says which register it used and, if there is one, the pointer. A
pointer can be created from the “New decision” window (section 8).

![The Card of Lampada with the preview of the reference REQ-2 open on the comment: the path IMPIANTO.md#REQ-2, the text of the requirement and the “Open the file” button](immagini/editor-06-riferimento-en.png)

## 7. Code review notes

A code review note records the comparison between a line of a CSC and the code of the system that the CSC describes:
it states whether the code confirms the line, contradicts it or leaves it incomplete, and cites the point of the code
from which this follows. The notes of a file `NAME.csc` are in the file `NAME.csc.notes.json`, next to the `.csc`;
“Code review notes” is also the name of the box that lists them in the Card.

The file is written by a program or a person outside the editor. The editor reads it and shows it; it does not write
it, create it or delete it. It does not write the cited source files either. The format of the file, the statuses and
the `bcdd notes` command, which performs the same check from the command line, are in section 16 of the grammar
(`GRAMMATICA_F1.en.md`) and are not repeated here.

Example. `Luce.csc` contains the guarantees `g2` (“The light switches itself off after a while”) and `g3` (“Shortly
before switching off, the light gives a warning to the person on the stairs”). The code is in `luce.c`, and line 17 is
`lampada_spegni();`. The file `Luce.csc.notes.json` contains two notes: `g2` confirmed by line 16, `g3` contradicted by
line 17, with the reason “the lamp switches off without any warning beforehand”. The `sorgenti` field of the file
(`../src`) says where to look for `luce.c`. In the Card of Luce the guarantee `g3` shows the label “contradicted by the
code” and the purple border.

**On the lines of the Card.** At the end of the first line of a guarantee that has a note, a label with the status of
the note appears. The statuses are listed from the most important to the least important:

- “contradicted by the code”: a filled label and, on the right side of the lines of the guarantee, a purple border;
- “incomplete”: a label with a purple outline only and the same border;
- “evidence not found” and “note outdated: the line has changed”: a dashed, dimmed label, without a border. These are
  the two statuses to review: the cited evidence is not found where the note says, or the line of the CSC has changed
  since the note;
- “not verifiable” and “confirmed by the code”: a label with dimmed text, without an outline and without a border.

If the line has several notes, the label shows the most important status, according to the order just listed, and the
number of the others. The background of the line never changes: it stays yellow (pending approval), green (approved)
or red (with an error), because it depends on the approval and on the check, not on the notes. Labels appear only in
the Card, not in the tree or on the Workbench.

**Preview.** When the mouse passes over the label a preview appears; a click keeps it open, as for references
(section 6). For each note (at most four; for the others “… and N more notes: see the list”) the preview shows the
status and, if different, the outcome declared by the note (“(the note says: contradicted)”), the source and the
date, the reason and the proposal (“Proposal: …”). For each item of evidence it shows the file and line cited and the
lines of the source around the point found (“text found at line M”); if the evidence is not found, it gives the reason.

At the bottom the preview shows “Check done at the last load: after changing the code, press Reload”. For a note that
does not record the text of the line it adds “the note does not record the text of the line: it cannot be told whether
the line has changed since the note”.

The “Open the file” button opens the source with the default application of the system, without moving to the line.

**Notes box.** In the Card of an entity or of a connector with notes, the box “Code review notes (N)” appears below
the lines. It lists the notes of the entity or of the connector, one per line, from the most important to the least
important according to the status. Each line shows the status, the identifier of the line (or “header”), the reason,
the source and the date. A click on a note highlights the line and opens its preview. Under the name in the Card,
next to the counter of unresolved references, there is a counter of the form “notes: 1 contradicted, 1 to review”,
which leads to the box. In the Card of the first element of each file (the first entity or the first connector) the
group “Notes to review in the file (K)” also appears, for the notes that have no line and for the problems of the
notes file:

- an invalid note or one with a missing field (“invalid note”);
- a note whose entity, connector or identifier does not exist in the `.csc` (“note without a line (orphan)”), for
  example after a rename: `bcdd rename` does not update the notes;
- a notes file that cannot be used, or with too many notes: the group gives the reason.

In the “Folders” box (section 1), next to each file with notes, the number of notes appears (“1 note”, “2 notes”)
and, if there are any, that of the contradicted ones (“(1 contradicted)”).

**When the editor reads again.** The notes are read and checked at every load of the folders. If the notes file
changes, the editor sees it when the window becomes active again, as for a changed `.csc` file (section 2), and
reloads automatically. The cited sources are not watched: after changing the code “Reload” is needed, and the preview
reminds that the check was done at the last load.

Notes are warnings only. They do not block “Approve”, saving, “Rename” or the other actions of the editor, and they do
not change the status of the entity (“Closed”, “Not closed”…) or the colour of the indicator in the tree. Notes do
not enter “Complete” and are not sent to the LLM.

## 8. Approving

Approving turns a line that is pending approval into a contract, with a reference to a decision in the register
(chapter 7 of the manual).
The approval is performed by `bcdd ratify`; the editor prepares the command and shows the outcome.

- In the Card of an entity or of a connector with yellow lines the list “Pending approval” appears, with one checkbox
  per line, and the “Approve the chosen lines” button. At the top of the “Pending approval” list the “Collapse” button collapses it to one line, with the
  sentence “Approval collapsed: reopen it to decide”. “Reopen” puts it back as it was. The list stays collapsed while
  the window is open; when the program is reopened it is expanded again.
- The form of a guarantee or of an assumption pending approval has the “Approve” button, for that line alone.
- In the Card of a connector, “Approve the whole connector” first shows the list of the lines that become a contract
  (“These will be approved:”) and of those that remain pending approval one by one, then asks for the reference. In an
  entity the guarantees are approved, not the header.
- If the chosen lines close items of “To be judged” (section 5), the confirmation has one more paragraph: “Approving also confirms
  that:”, with one line per item, for example “g1a says the same thing as g1, in more detail.” Whoever approves judges that
  consistency. The paragraph appears for one line, for the chosen lines and for the whole connector, and it is updated each time a
  checkbox is ticked or cleared.

The form shows the register of the file (section 6), for example “Decision register: WORK_REGISTER.md”. Above the field
“Decision reference (for example D-12)” there is the menu “Choose a decision from the register”: a drop-down list with
a search field that filters by number or title, with the most recent decision at the top.

Each item of the menu shows the number, a short title, the status if it is not closed and how many lines the decision
has already approved (for example “· 3 lines in 2 files”). Decisions with the status `Superseded` (or `Superato`) do
not appear. Choosing an item writes the number in the field and does not change the register: the approval results
from the `STATUS RATIFIED BY` line that `bcdd ratify` writes in the `.csc` file.

Below the field appear the register row and, as in the preview, “approves N lines in M files of the open folders” with
the list of the files. The field can still be written by hand, but the approval button is enabled only if the number
has the form `D-` followed by digits and is a decision in the register, in any status. For a number missing from the
register the form says so and offers the “New decision D-n” button, with the number already filled in; a decision just
added to the register by hand becomes visible after “Reload”. For a number already used in a `.csc` file of the open
folders but missing from the register, the “New decision D-n” button is not offered: the meaning of the number must be
written in the register by hand. Without a register, approval is possible only through “New decision”. With a register
that cannot be used (for example a wrong pointer or a file that cannot be read) the approval button stays disabled,
with the reason, until the register is corrected. When the button is clicked, the editor reads the register again from
disk: if the number is no longer there, it does not approve and says so. Below the field the editor also shows the
first free number, for example “First free number: D-3”, without writing it in the field: the number is not reserved.

**New decision.** The “New decision” button, next to the menu, opens a window with six fields:

- “ID”: proposed with the first free number;
- “Date (YYYY-MM-DD)”: today's date;
- “Who decides”: the value used last time;
- “What it approves”: derived from what is being approved, for example `Comando.csc, Comando: whole connector`;
- “Why”;
- “Status”: “Closed”, “Open” or “In progress”.

“Record and approve” stays disabled as long as a field is empty or not valid. An ID already present in the register,
or already used as `RATIFIED BY` in a file of the open folders, is refused. Clicking the button writes a row after the
last decision of the register, saves the previous text of the register in `WORK_REGISTER.md.prima` and then approves
with that number. If the approval fails, the row stays in the register and the message says so; “Undo the last action”
puts the `.csc` file back as it was and does not remove the row from the register. “Cancel” closes without writing.
The editor does not change or remove the existing rows of the register.

**Without a register.** If the file has no register, the window offers two choices: “The register is not there: I
create it in PATH”, which creates a new register, and “The register is in another folder…”, which uses an existing
register.

With the first choice the editor creates `WORK_REGISTER.md` in the main folder, not in the folder of the file. The
subfolders find it by going up: a model divided into subfolders therefore has a single register and a single numbering
of the decisions. For a file in an open folder outside the main folder, the register is created in the folder of the
file. After the write the editor warns if some open folders do not find the register created. The new register is in
the language of the editor; the following rows follow the language of the register.

The second choice opens a file chooser for a `.md` file with decisions. The editor writes in the main folder a pointer
to that file (section 6) and records the decision in the register indicated. If another open folder already has a
register, the window proposes this choice first, with that register, and warns: “the open folders already have the
register PATH: a new register would start again from D-1”. “Change…” chooses another file, and creating a new register
remains possible. If the main folder already contains a `WORK_REGISTER.md` without decisions, the editor does not
replace it. With the second choice it adds a pointer at the end of the file (“I add a pointer at the end of
WORK_REGISTER.md”); without the second choice, the first decision must be added by hand.

The approval is not performed if the file has errors or unrecognised lines: the editor says so and lists the problems.
Several lines approved together count as a single action for “Undo the last action”.

An approved line is not changed. “New version”, in the Card of an entity or of a connector with approved lines,
asks for “What changes” (one sentence), the “Version number” (proposed with the last digit increased) and which
approved lines return to pending approval. “Prepare the version” writes the `-- VERSION` comment with the number and
the sentence above the header, puts the new number in the header and sets back to `STATUS HYPOTHESIS` the header of a
connector and the chosen lines. These lines are changed and approved again like the others (chapter 10).

“New version” can cover several files together. In the Card of an entity, below the form, the section “Related files too” lists
the entities of the parts and the offered and used connectors that have approved lines, one per block, with the file name. Each
entry has the “Include” box (the entity of the Card is included, the others are not), its own “Version number” and its own
approved lines, with the “All approved lines” box; the sentence “What changes” is a single one and ends up in the `-- VERSION`
comment of every included block. The editor prepares all the files before writing one: if a check fails, nothing is written. If a
write fails after the first ones, the files already written are put back as they were. The whole “New version” is a single action
for “Undo the last action”: if one of the files was changed by another program after the write, none of them is put back.

When an action is refused because of approved lines (sections 3 and 9), the button “New version of these N files…” opens the same
form with the entries of the blocking blocks already included and the lines to return to pending approval already chosen; if
with the choices made the action would still be blocked, the form says so (“With these choices … remains blocked by: …”). After
the write the action is not repeated by itself: the message says “… can now be repeated”. The lines that “New version” does not put back
(for example an approved `BIND` line) get no offer: the message names them, and they must be changed by hand in the file.

![The form “Approve the whole connector: Comando” with the list “These will be approved:”, the decision register WORK_REGISTER.md with the menu “Choose a decision from the register” and the “New decision” button, the “Decision reference” field with D-3, the notice that D-3 is not in the register with the “New decision D-3” button, “Approve” disabled and “Cancel”](immagini/editor-07-approva-en.png)

**After a copy for a new design.** In the copy (section 1) the approved lines have returned to pending approval and are approved again like the others. The decision register is the original one, indicated by a pointer file: the decision menu of “Approve” shows the decisions of the original, including that of the copy, and the first free number continues the numbering of the original. After “Open the copy”, “Undo the last action” is disabled.

## 9. Renaming

A name is changed in all the files of the open folders with a single command, `bcdd rename`, after a preview. There
are three buttons:

- “Rename…”, in the Card of a connector or of an entity: it changes the name of the connector or of the entity and
  that of its file;
- “Rename the part…”, on the Workbench: it changes the name of the part chosen in the inside view;
- “Rename the identifier…”, in the form of a guarantee or of an assumption and in the text box of a `GUARANTEE`,
  `ASSUME` or `SCENARIO` line: it changes the identifier.

The form has the field “New name”. “Show what changes” lists the renamed files and the lines before and after; the
texts that contain the old name (comments and strings) have a checkbox, preset according to the proposal of `bcdd`,
to choose whether to change them. Approved lines stay unchanged (“stays …: approved line”), and the preview confirms that the
`bcdd` check stays the same. “Rename” writes all the changes or none; files outside the open folders do not change.

If the name appears in approved lines, the rename is refused: the form lists the approved lines that block it and offers
“New version of these N files…” (with a single file, “New version of FILE…”) for the files that contain them, even if they differ
from the file of the element (section 8). When a connector or an entity is renamed, the approved lines with a decision of their own in the block
must be put back to pending approval as well: they also block the rename once the header is back to pending approval. A rename is not part of “Undo the last action”: to go
back to the previous name, the element is renamed again, as the message shown after the rename indicates. If a rename stops halfway (for
example because the program was interrupted), a bar reports it on opening and blocks every write until “Recover” is
chosen, which puts the files back as they were. The complete rules are in section 15 of the grammar.

![The preview of the rename of the connector Comando to ComandoLampada: the renamed file, the lines changed in Comando.csc, Lampada.csc and Pulsante.csc, the comment of LuceScale with the checkbox and the “Rename” button](immagini/editor-08-rinomina-en.png)

## 10. Language, theme and files

**Language.** The “English” and “Italiano” buttons of the top bar change the language of the interface and of the
messages of `bcdd`; the choice is remembered. At start-up the following apply, in order: `--lang`, the remembered
choice, the environment variable `BCDD_LANG`, the language of the system, English. The language cannot be changed while
there is an unsaved change or a round of Complete open.

**Theme.** The “Switch light/dark theme” switch, next to the language, changes from the dark theme, which is the
default, to the light theme and back; the choice is remembered and also applies at later start-ups, start screen
included.

**What the editor writes.** The `.csc` files are written only through `bcdd` (`save`, `new`, `ratify`, `rename`,
`refine`). The editor writes directly only the decision register and the pointers (sections 6 and 8) and, in the copy for a new design (section 1), the folders, the copied note files and the pointers; the `.csc` files of the copy are written with `bcdd save`. Next to the
files the following may appear:

| File | Who writes it and why |
|---|---|
| `NAME.csc.prima` | `bcdd save`: the text as it was before the last write (or the removed file), used by “Undo the last action” |
| `NAME.csc.giro` | `bcdd refine`: a round of Complete left open; on reopening the entity or the connector the editor offers to resume it or to close it |
| `NAME.csc.dialogo` | `bcdd refine`: questions and answers of Complete |
| `NAME.csc.domande.json` | `bcdd refine`: the questions of Complete kept for later |
| `NAME.csc.coerenza.json` | `bcdd consistency`: the result of “Check consistency” for the chosen CSC or entity, with the choices made on the conflicts |
| `NAME.csc.semplifica` | `bcdd simplify`: the proposals of “Simplify” not yet written or closed; removed by “Write the new version” or “Write nothing” |
| `.bcdd-rinomina` | `bcdd rename`: the journal of a rename in progress; it remains only if the rename stopped halfway |
| `WORK_REGISTER.md` | the editor, with “New decision”: a decision row added to the register, or a new register with the first row. With “The register is in another folder…”, a new pointer or a pointer added at the end of a `WORK_REGISTER.md` without decisions |
| `WORK_REGISTER.md.prima` | the editor: the register as it was before the last row added, for restoring it by hand; it is not used by “Undo the last action” |
| `.NAME.bcdd-copia` (containing `.bcdd-copia`) | the editor, during “Copy for a new design…”: the working folder in which the copy is made; at the end it becomes the folder `NAME`, and if the copy is interrupted it is removed by itself at the next copy towards the same name |
| `WORK_REGISTER.md` in the copy | the editor, with “Copy for a new design…”: a pointer file towards the original register; in the original register the decision row of the copy is added |

The editor creates no position files: the drawing of the Workbench is recalculated every time from the text. The
Markdown documents are only read; in the decision register the editor adds rows, without changing or removing the
existing ones and without changing the status of a decision.

**Configuration.** The editor remembers its settings in the `bcdd-editor` folder, in `$XDG_CONFIG_HOME` or `~/.config`
on Linux and in `%APPDATA%` on Windows, never in the project folder. The files are `lingua` (the language), `tema` (the
theme, `notte` or `giorno`), `cartella` (the folders of the last opening), `cartelle-memoria` (the set of folders for
each main folder, section 1) and `chi` (the last value of “Who decides”, section 8).

**Network.** The editor does not use the network. Only “Complete”, “Check consistency” and “Simplify”, through `bcdd refine`, `bcdd consistency` and
`bcdd simplify`, send data to the language model: with Claude Code or, if configured, with a local model; the data sent is described on the “About this site” page.

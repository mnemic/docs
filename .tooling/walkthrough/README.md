# Page walkthroughs

Run a page's shell commands in page order, with only the substitutions a profile lists, and check each command's output against the page.

```bash
pwsh .tooling/walkthrough/Invoke-Walkthrough.ps1 \
  -Page quickstart.md \
  -Profile .tooling/walkthrough/profiles/container.json \
  -Set 'image=example/mnemic-server:test,name=walk-quickstart,port=15830,studioport=15832'
```

The walker prints its transcript as it goes, writes it to a file and names the file on its last line. It runs under PowerShell 7 on Windows and Linux, and under Windows PowerShell 5.1, where the command is `powershell -NoProfile -ExecutionPolicy Bypass -File .tooling/walkthrough/Invoke-Walkthrough.ps1` with the same arguments.

## Walk a page

| Parameter | What it does |
|---|---|
| `-Page <path>` | The page to walk. |
| `-Profile <path>` | The profile: every way the walk departs from the page. A walk always names one, even a profile that departs in nothing. |
| `-Set 'name=value,...'` | The values of the profile's parameters, as comma-separated pairs. |
| `-Shell bash` | The default. Runs the page's `bash`, `sh` and `shell` blocks. |
| `-Shell pwsh` | Runs the page's `powershell`, `pwsh`, `ps1` and `ps` blocks. |
| `-From <heading>` | Starts the walk at this heading, named by its text or by its anchor. |
| `-To <heading>` | Ends the walk with this heading's section, including its subsections. |
| `-Transcript <path>` | Writes the transcript here. By default it goes to `walkthrough/<page>-<time>-<id>.txt` in the temporary folder. |
| `-TimeoutSeconds <n>` | Stops one attempt of a block after this many seconds, 900 by default, with every process the block started. |
| `-KeepWorkDirectory` | Keeps the walk's folder and the block files the walker wrote, which are otherwise deleted when the walk ends. |

The walker exits with:

| Exit code | When |
|---|---|
| `0` | Every block ran and every output matched the page. |
| `1` | The walk failed: a block failed, printed something else or ran out of time, the profile refused a line, or something the cleanup removes exists already. |
| `2` | The walk could not start: a missing page or profile, an invalid profile, a missing value, a heading `-From` or `-To` names that the page lacks, or no shell to run the blocks in. |

bash blocks run in Git Bash on Windows, which the walker finds beside `git`, and in `bash` on Linux and macOS, bash 3.2 or later. PowerShell blocks run in `pwsh`, or in Windows PowerShell where no `pwsh` is installed. `MNEMIC_WALKTHROUGH_BASH` and `MNEMIC_WALKTHROUGH_PWSH` name another executable.

## What the walker runs

The walker reads the page's fenced blocks in page order:

- A block of the walked shell runs. A block of any other language is left alone unless it has a title.
- A block whose info string carries `title="<path>"` is written as that file, in any language, relative to the folder the walk is in, and its folders are made. The title is a relative path without `..`. A titled shell block is written, not run.
- A block whose info string carries `no-run`, such as ` ```bash no-run `, is shown in the transcript and never run or written. Mark a command the walk cannot run this way: an interactive session, a step on another host, or a command with a value the reader fills in.
- A `text` block after a paragraph ending `It prints:` is compared with the standard output of the block before it.
- A page that shows one step in bash and in PowerShell, a block and its twin one after the other, can follow both with one `It prints:`, which the walk compares with the twin it runs. An output after a block of the other shell alone is not compared.

An output matches the page by the grammar every guide harness follows, in [What an output matches](../STYLE.md#what-an-output-matches): `<uuid>`, `<instant>`, `<n>`, `<hex>` and `<fingerprint>` stand for a value inside a line, and a line that is exactly `...` for any number of lines. The walker reads the page by that grammar's line rule too, as the harnesses read theirs, so a carriage return inside a line of the page stays part of it. Standard error is shown in the transcript and never compared.

### One shell, as a reader's terminal

Each block runs in a new process. The walk carries the shell's state from one block to the next, as a reader's terminal keeps it: the current folder, the environment, the shell's variables and its functions. A variable a block removes stays removed. The first block starts in an empty folder of the walk's own. Standard input is empty and no block has a terminal, so `docker exec -it` needs a substitution that drops `-it`.

A process a block starts ends with the block. When the block's shell exits or runs out of time, the walker stops every process the block started that still runs, a process in the background among them, and the transcript names each one. So a page starts a server in a container, never in the background of one block for the next to use.

On Windows a job object holds every process started under the block's shell, the processes of Git Bash among them. On Linux each process carries a marker in its environment that the walker finds in `/proc`. On macOS, which has no `/proc`, the walker stops the shell's process tree at the timeout, and a process left in the background keeps running.

A bash block runs under `set -Eeuo pipefail`. When a command fails, the walker names the line it starts on, also for a command continued over several lines. Under `pipefail` a pipeline fails when any of its commands fails, so a page prints the line it looks for with `grep` rather than testing for it with `grep -q`, which ends the pipeline early. Git Bash passes arguments to programs unconverted (`MSYS_NO_PATHCONV=1`), as bash on Linux does, so `-v mnemic-data:/data` reaches Docker as written.

A PowerShell block runs with `$ErrorActionPreference = 'Stop'`, and from PowerShell 7.3 with `$PSNativeCommandUseErrorActionPreference = $true`, so a native command that fails stops the block. Windows PowerShell 5.1 has no such setting: there a failing native command fails the block when no later native command succeeds, and a native command's standard error redirected inside the block (`2>$null`) fails it. Walk PowerShell pages with PowerShell 7. PowerShell variables carry over as CliXml keeps them: a string, a number, a date, an array or a hash table comes back as it was, and any other object as a copy of its properties, without its methods.

### Before and after the blocks

Before the first block runs, the walker applies the profile's substitutions to every block, file and output it will use. It stops there when a line matches a refusal, a title leaves the walk's folder, `It prints:` is followed by a block that is not `text`, or the walked range holds no block of the walked shell. It also stops, and leaves the object alone, when a container, volume or network the cleanup removes exists already, since another walk owns it.

The walk then stops at the first block that fails, prints something other than the page shows, or runs longer than `-TimeoutSeconds`, and lists the blocks it did not reach. Once the blocks start, the cleanup removes every container, volume and network the profile names or labels, however the walk ends.

## Profiles

A profile is a JSON file that lists every way a walk departs from the page. This one walks a page's container commands on a container, a volume and a port of the walk's own:

```json
{
  "description": "Runs a page's container commands on a container, volume and port of its own.",
  "parameters": ["image", "name", "port"],
  "substitutions": [
    { "find": "ghcr.io/mnemic/mnemic:1", "replace": "{{image}}" },
    { "find": "--name mnemic", "replace": "--name {{name}}-1" },
    { "find": "docker logs mnemic", "replace": "docker logs {{name}}-1" },
    { "find": "mnemic-data", "replace": "{{name}}-data" },
    { "find": "127.0.0.1:5150:5150", "replace": "127.0.0.1:{{port}}:5150" }
  ],
  "refuse": [
    {
      "pattern": "(?<!\\d)5150:\\d",
      "reason": "publishes the host's port 5150, where a reader's own server listens"
    }
  ],
  "retries": [
    { "contains": "docker logs", "forSeconds": 60, "everySeconds": 1 }
  ],
  "cleanup": {
    "containers": ["{{name}}-1"],
    "volumes": ["{{name}}-data"]
  }
}
```

| Key | What it holds |
|---|---|
| `description` | Required. One sentence saying what the walk departs from and why. |
| `parameters` | The names whose values `-Set` gives. `{{name}}` in any other string of the profile becomes the value, which a refusal's pattern matches literally. A declared name without a value, a value for an undeclared name and an undeclared `{{name}}` each stop the walk. |
| `substitutions` | An ordered list of `find` and `replace` pairs: literal, case-sensitive text within one line. They apply in one pass to every block the walk runs, every file it writes and every output it compares. |
| `environment` | Names and string values of the environment variables every block gets. |
| `refuse` | A list of `pattern` and `reason` pairs. The pattern is a .NET regular expression, and a line of a block or file that matches it once substituted stops the walk before its first block. The reason completes the sentence "the profile refuses this line, which …". |
| `retries` | A list of rules. A block that holds the `contains` text and fails, or prints something other than the page shows, runs again every `everySeconds` (1 by default) for up to `forSeconds`, from the shell state it started in. It models a reader who waits a moment, as for a server's log line. |
| `cleanup` | The `containers`, `volumes` and `networks` the walk removes when it ends, whether it passes or fails, and `labels`, `key=value` Docker labels: the cleanup also removes every container, volume and network that carries one. A container goes with its anonymous volumes. The transcript then lists them with `docker ps -a`, `docker volume ls` and `docker network ls`. |

A key outside this table stops the walk, so a misspelt key never passes silently.

A find that begins or ends with a letter, a digit, `_`, `.` or `-` matches only where the page has none of these next to it. So `--name mnemic` leaves `--name mnemic-replica` alone, and `ghcr.io/mnemic/mnemic:1` leaves the tags `1.0` and `10` alone. Each substitution changes only the page's own text, never another's replacement, and where two match at one place, the one listed first applies.

A profile can route a command through a wrapper the host requires, such as a limiter on concurrent builds, with a substitution like `{ "find": "cargo build", "replace": "<limiter> cargo build" }`, which the transcript lists with the others.

### The profiles here

Both profiles take the parameters `image`, `name`, `port` and `studioport`, and both fail closed: they refuse a line they cannot map onto the walk's own objects. A page that needs more, such as a second container, gets a profile that maps it. Each refuses a line that still uses the host's port 5150 or Studio's port 5152 or names another image of `ghcr.io/mnemic/mnemic`, and a line that prunes.

[container.json](profiles/container.json) walks the server container's `docker` commands:

- It puts the image in place of `ghcr.io/mnemic/mnemic:1`, the container `<name>-1` in place of `mnemic` in the `docker` commands that name it, and the volume `<name>-data` in place of `mnemic-data`.
- It publishes the walk's port on loopback in place of the host's port 5150, and the walk's `studioport` in place of Studio's 5152, in `-p`, `--publish` and `127.0.0.1:` forms and in `localhost:` and `127.0.0.1:` addresses. It drops `-it` from `docker exec`.
- It refuses a line that names or works on a container other than `<name>-1` or a named volume other than `<name>-data`, starts a container without `--name` (`docker run --rm` in the foreground aside), or changes a network.
- Its refusals read a command continued over several lines, by backslashes in bash or by backticks in PowerShell, as one command.
- It retries `docker logs` and `mnemic-shell`, which a server still starting refuses, for up to 60 s, and removes the container, with its anonymous volumes, and the volume.

[compose.json](profiles/compose.json) walks `docker compose` commands as the compose project `<name>`:

- It sets `COMPOSE_PROJECT_NAME`, and puts the image and the walk's ports in place of `ghcr.io/mnemic/mnemic:1`, the host's port 5150 and Studio's 5152, in the blocks and in a titled `compose.yaml`.
- It refuses a line that names a project of its own among `docker compose`'s options or sets `COMPOSE_PROJECT_NAME`, or works on a container, volume or network with `docker` rather than `docker compose`.
- It refuses a compose file that names a container, volume, network, secret or config of its own (`container_name:`, an indented `name:`) or uses an `external:` one.
- It retries `docker compose logs` for up to 60 s, and removes everything labelled `com.docker.compose.project=<name>`: `<name>-mnemic-1`, `<name>_mnemic-data`, `<name>_mnemic-backups`, `<name>_default` and whatever else the project made.

## The transcript

The transcript names the page, the profile and its values, the shell and its version, the range, the walk's folder and the start time. Under `As written, except:` it lists each substitution once, with the page lines it changed or `not used on this page`, then the environment, the retries, the refusals and what the cleanup removes. So "as written" means "as written but for these".

Then, in page order, it shows each block as it ran after substitution, with its exit code, duration and attempts, the processes the walk stopped, its standard output and standard error, and whether the output matched. It also shows each file the walk wrote, each `no-run` block, and the cleanup with its listings and a `Left behind:` line. It ends with `Result: passed` or `Result: failed`. A problem is a line that starts `<page>:<line>:`, where the page is named by its path in its repository, such as `quickstart.md:42: the block exited with 1 at this line`.

A block's output appears as the walk compared it, cut into lines by the output grammar, without the spaces and tabs at the end of a line or the empty lines at the end. A line of the page or of the output shows each control character other than a tab, and each line or paragraph separator, by its code point, such as `<U+000D>` for a carriage return. So a line that differs from the page by such a character also differs in the transcript.

## Test the walker

[`fixtures/Test-Walkthrough.ps1`](fixtures/Test-Walkthrough.ps1) walks the fixture pages in [`fixtures/pages`](fixtures/pages), and a page it writes with a carriage return inside a line, and checks each transcript for its exit code, for lines that must appear exactly once and for text that must never appear. `-Only` runs the cases whose label matches a wildcard.

The pages without Docker prove block order, titled files, `no-run`, a matching output with every placeholder, every form of the output grammar and each line it refuses, how the transcript shows a control character in a line, a loop over two rows that end with a carriage return, the substitution listing with its boundaries, the profile's environment, a range, a refusal, a cleanup that lists several names of each kind, a retry, both shells and twin blocks. They also prove that a differing output and a failing command, one continued over several lines among them, are each named by page and line. A process left in the background and a block that runs out of time are stopped with every process they started. The case of the process left in the background does not run on macOS, where the walker cannot find it, and the test prints `SKIP` for it. The shipped profiles refuse the lines they cannot map. The script also holds [`CommandLine.psm1`](CommandLine.psm1), the one quoting of a command-line argument that the walker and the script share, to the quoting cases of the Mnemic repository's release scripts. [`Invoke-Checks.ps1`](../Invoke-Checks.ps1) runs these cases with the manual's other checks before a change lands on `main` ([where the lint runs](../STYLE.md#where-it-runs)).

With `-Image`, the Docker cases run a server container and a compose project on that image. They check that a walk which fails still removes its container, its anonymous volumes and everything its compose project made, and that a walk leaves alone a volume it finds already there:

```bash
pwsh .tooling/walkthrough/fixtures/Test-Walkthrough.ps1 \
  -Image example/mnemic-server:test \
  -Name walk-fixture \
  -Port 15830 \
  -ComposePort 15831
```

## See also

- [House style](../STYLE.md)
- [Container profile](profiles/container.json)
- [Compose profile](profiles/compose.json)

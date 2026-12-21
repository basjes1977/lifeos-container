# Add-ons: lifeos-imap and Commonbook

Two projects work with this container. You can use each without the other.

- [lifeos-imap](https://github.com/basjes1977/lifeos-imap) gives LifeOS mail over IMAP and SMTP. It runs inside the
  container.
- [Commonbook](https://github.com/getcommonbook/commonbook) indexes your git repositories, so an agent can ask what
  already exists before it builds something. Its server runs outside the container; the container is a client.

Both guides below were run by the boot test on Linux amd64 and on a Mac with Apple Silicon. A step that was not run is
marked "not tested". [TESTED.md](TESTED.md#add-ons) has the details, and says how to run the tests yourself.

## lifeos-imap

lifeos-imap is a tool inside LifeOS: it lives in `~/.claude/LIFEOS/TOOLS/Imap/` and uses LifeOS's own mail helpers. That
folder is on the volume, so the tool, its settings and the password survive a recreate. Whether they survive a LifeOS
update is not tested.

### Before you start

You need a mailbox with IMAP and SMTP, and a finished LifeOS first run, `/LifeOS setup`
([INSTALL.md](../INSTALL.md#8-the-lifeos-first-run)). Without that run the folder in step 1 does not exist. `git` and `bun`
are already in the container.

The automatic test has no Claude login, so it placed LifeOS in another way. lifeos-imap after a real `/LifeOS setup` is not
tested.

### 1. Put it in place

Log in with `ssh -p 2222 agent@127.0.0.1`, then:

```sh
cd ~/.claude/LIFEOS/TOOLS
git clone https://github.com/basjes1977/lifeos-imap.git Imap
cd Imap
git checkout --detach 6f961f7      # the commit we tested
bun install --frozen-lockfile
bun test imap.test.ts              # lifeos-imap's own tests; they need no mail server
```

Leave out the `git checkout` line for the newest version (not tested).

### 2. Describe your mailbox

Ask the tool where the account file goes:

```sh
cd ~/.claude/LIFEOS/TOOLS/Imap
dir=$(bun -e 'import { credentialDir } from "./imap.ts"; console.log(credentialDir())')
mkdir -p -m 700 "$dir"
cp account.example.json "$dir/main.json"
chmod 600 "$dir/main.json"
```

Edit `$dir/main.json` (`echo "$dir"` shows the folder): fill in your address, and the host and port of your IMAP and
SMTP server. Leave `"password"` as `{ "env": "IMAP_PASSWORD" }`. The test wrote this file directly instead of editing
the example.

lifeos-imap refuses a password written in this file, a file that others can read, and a connection without valid TLS. All
settings are in its [REFERENCE.md](https://github.com/basjes1977/lifeos-imap/blob/main/docs/REFERENCE.md#account-file).

### 3. Store the password

Many providers let you make an app password for one mailbox. Use one of those, not the password of your account. Store it
with LifeOS's own tool, so that it is never on a command line:

```sh
cd ~/.claude && bun LIFEOS/TOOLS/Secrets.ts set IMAP_PASSWORD     # type or paste it at the prompt
bun LIFEOS/TOOLS/Secrets.ts has IMAP_PASSWORD                     # prints "IMAP_PASSWORD yes", never the value
```

Typing at the prompt is not tested; the test sent the password on standard input. You can do that from your own machine,
with the password in a file there (not tested in this form):

```sh
ssh -p 2222 agent@127.0.0.1 'cd ~/.claude && bun LIFEOS/TOOLS/Secrets.ts set IMAP_PASSWORD' < password-file
```

The password is now in `~/.claude/.env` on the volume, which is not the `.env` of this repository. It is readable only
by the agent user. That means the agent can read it, and your [backup holds it
unencrypted](WHAT-IS-NOT-SAFE.md#the-backup-holds-secrets). lifeos-imap can also read it [from another
source](https://github.com/basjes1977/lifeos-imap/blob/main/docs/REFERENCE.md#password-sources), such as a password
manager.

### 4. Check it

Both commands open the mailbox read-only:

```sh
cd ~/.claude/LIFEOS/TOOLS/Imap
bun imap.ts profile           # server, capabilities, special folders
bun imap.ts list "" 5         # the five newest messages in INBOX
```

The test used a test mail server. A real provider is not tested.

If your mail server's certificate comes from your own certificate authority, put the path of that CA file in
`SSL_CERT_FILE` ([Bun's documentation](https://bun.com/docs/runtime/environment-variables)).

What stops the agent from sending mail unasked is in lifeos-imap's own
[INSTALL.md, step 5](https://github.com/basjes1977/lifeos-imap/blob/main/INSTALL.md#5-know-what-guards-it). It works the
same in the container.

## Commonbook

### 1. Install the server

The server runs outside the container, on the same machine or on another one. Install it with Commonbook's own guide,
`docs-site/src/content/docs/start/install.md` in its repository. What to know before you start, from its documentation and
source (version 0.1.0):

- It needs no API key and no outside service for its search. The models run on the server's CPU and are downloaded once,
  about 240 MB.
- Every client needs a token: one shared `COMMONBOOK_MCP_TOKEN` of at least 32 characters, or one per agent in
  `COMMONBOOK_MCP_TOKENS`, each written as `name:sha256hex`.
- Your git tokens stay on the server, so the agent in the container never holds them. Public GitHub repositories need no
  token, but GitHub then allows
  [60 requests an hour](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api).
- Only the MCP server is published, on `127.0.0.1:8080`. `GET /healthz` answers `ok` without a token.

To make a token entry for one agent (not tested):

```sh
docker compose run --rm -T --no-deps mcp commonbook-mcp --hash-token < token-file
```

### 2. Turn on the client packages

The client needs `jq` and `python3`. Add `commonbook` to `AGENT_FEATURES` in `.env` and run `docker compose up -d`. The
packages are installed at every start, and the agent gets no sudo for them. Like all Alpine packages here, they are not
pinned.

### 3. Choose how the container reaches the server

| Where the server runs | URL |
|---|---|
| Another machine | `https://commonbook.example.org/mcp` |
| The same Linux machine | `http://mcp:8080/mcp` |
| The same Mac | `http://host.docker.internal:8080/mcp` |

None of these three routes is tested as described. The test reached `http://mcp:8080/mcp` with the whole server on the
container's network.

Another machine: put a reverse proxy with TLS in front of the server, as Commonbook's page *Running it for a team* says.

The same Linux machine: the server listens on the host's `127.0.0.1`, and whether the container can reach that is not
tested. Put the MCP server on this container's network instead. Add this `compose.override.yaml` to the Commonbook folder,
and run `docker compose up -d` there after this container is up:

```yaml
services:
  mcp:
    networks: [default, lifeos]
networks:
  lifeos:
    name: lifeos-container_default     # this repository's project network
    external: true
```

The token then crosses the Docker network unencrypted.

The same Mac: this uses the path in the
[Mac guide](MAC.md#the-container-can-reach-services-on-your-mac). If you added the firewall rule from that section, it
probably blocks this too.

If you closed outgoing traffic, allow the Commonbook host in your proxy.

### 4. Copy the token into the container

From your own machine, over ssh:

```sh
ssh -p 2222 agent@127.0.0.1 'umask 077 && cat > ~/.claude/commonbook.token' < ~/.commonbook/agent.token
```

It goes in `~/.claude` because that folder [survives a recreate](MAINTENANCE.md#what-stays-and-what-goes). The installer
refuses a token file that others can read. The agent can read it, and so can anyone with your backup. The test used the
shared token; a token per agent is not tested.

### 5. Install the client

Log in to the container over ssh. Do not run this from inside a Claude Code session, which refuses it:

```sh
git clone https://github.com/getcommonbook/commonbook.git ~/commonbook
~/commonbook/integrations/claude-code/install.sh --url https://commonbook.example.org/mcp \
  --token-file ~/.claude/commonbook.token
claude mcp get commonbook
```

For one of the `http://` URLs above, add `--allow-insecure-http`. The test used that form, at Commonbook commit
`defbe7d`; an `https://` URL is not tested.

According to its source, the installer adds the skill `search-before-you-build`, a hook with three entries in
`~/.claude/settings.json` (after a backup), and the MCP server. `~/commonbook` itself is not on the volume. Clone it again
to update, or to remove the client with `install.sh --uninstall` (not tested).

### 6. Check it

This asks the server a question without Claude Code. The token goes through a file, so it is not on a command line. The
test sent the same three requests, but not this block as typed:

```sh
URL=https://commonbook.example.org/mcp
hdr=$(mktemp) && chmod 600 "$hdr"
printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' < ~/.claude/commonbook.token)" > "$hdr"
H=(-H @"$hdr" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream')
SID=$(curl -si "$URL" "${H[@]}" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"curl","version":"0"}}}' \
  | tr -d '\r' | awk 'tolower($1) == "mcp-session-id:" {print $2}')
curl -s -o /dev/null "$URL" "${H[@]}" -H "Mcp-Session-Id: $SID" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
curl -s "$URL" "${H[@]}" -H "Mcp-Session-Id: $SID" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"find_existing","arguments":{"intent":"read mail over IMAP","k":5}}}' \
  | sed -n 's/^data: //p' | jq -r '.result.content[0].text'
rm -f "$hdr"
```

### What leaves the container

According to Commonbook's *Claude Code* page, the hook sends the first 1000 characters of every prompt of four words or
more to the server, with your token. Fenced code blocks are removed, but it does not look for secrets. The server keeps
that text for 30 days by default (`COMMONBOOK_SEARCH_RETENTION_DAYS`).

To send no prompt text, install without `--url` or delete `~/.claude/commonbook/hint.json`. To switch the hook off, set
`COMMONBOOK_HINT=0`.

## Together: Commonbook finds lifeos-imap

Commonbook can index lifeos-imap and this repository. In the server's `repos.yaml`:

```yaml
sources:
  - type: github
    user: basjes1977
    include: ["lifeos-imap", "lifeos-container"]
```

After the next sync, a `find_existing` question for "read mail over IMAP" returns lifeos-imap. The test asked it with curl;
an agent asking through Claude Code is not tested.

## Moved

- <a id="testing-this-guide"></a>Testing this guide: [TESTED.md](TESTED.md#add-ons)

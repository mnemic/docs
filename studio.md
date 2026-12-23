# Studio

Run statements, browse documents and administer a Mnemic server in Studio, in your browser or as a Windows application.

## Before you start

- You need a server. The quickstart's container `mnemic` serves Studio on port `5152`, which its `docker run` publishes on `127.0.0.1` ([quickstart](quickstart.md#server-container)).
- The Studio the server serves needs only a browser. The desktop application runs on Windows x64 and draws its window with the Microsoft Edge WebView2 Runtime, which Windows 11 includes.
- `sa`, the server's administrator, may do every task on this page. Another user sees and changes what its roles allow ([users and roles](MqlReference/auth-admin.md)):
  - To back up a database or change its schema: `Admin` or `Owner` on it, which give the `DDL` permission that `BACKUP` and a migration need.
  - To create a user and grant it a role: `Owner` on the server, which gives `UserAdmin` on every database.
  - To create or drop a database, to restore one, to back up or restore the server's identity, and to rotate the certificate: no role gives these, so only `sa` may.
  - To give a role a server permission, to change, grant or take away a role that carries one, and to change or delete a user who holds one: only `sa` may ([server permissions](MqlReference/auth-admin.md#server-permissions)).
- The examples use the [sample database](MqlReference/sample-database.md) `shop`, which each client guide creates.
- With mutual TLS on, your browser opens the Studio the server serves only with a client certificate that one of the server's client authorities issued, on loopback too ([mutual TLS](security.md#mutual-tls)). Studio's own connection to the server presents a certificate the server issued for it, so it needs nothing more of yours.

## Get Studio

The server serves Studio, so a browser needs nothing installed ([open the Studio the server serves](#open-the-studio-the-server-serves)). To run Studio as a Windows application, install it from downloads.mnemic.io, where each Mnemic release publishes it:

1. Download the latest release's Setup, [`MnemicStudio-win-Setup.exe`](https://downloads.mnemic.io/studio/MnemicStudio-win-Setup.exe). In PowerShell, these commands download it:

   ```powershell no-run
   $studio = 'https://downloads.mnemic.io/studio'
   Invoke-WebRequest "$studio/MnemicStudio-win-Setup.exe" -OutFile MnemicStudio-win-Setup.exe
   ```

2. Run `MnemicStudio-win-Setup.exe`. It installs Studio for you alone, without administrator rights, and starts it.

3. While the Setup is unsigned, Windows SmartScreen may stop it with `Windows protected your PC`. Choose **More info**, check that the app is `MnemicStudio-win-Setup.exe`, and choose **Run anyway**.

4. Check it worked. The window Mnemic Studio opens, and **Mnemic Studio** is in the Start menu. [Connect to a server](#connect-to-a-server) goes on from there.

Studio updates itself. Each time it starts, it looks for a newer release on downloads.mnemic.io and downloads it in the background. Once you close the last Studio window, the new release replaces the one you ran, and Studio runs it from its next start. Studio never restarts while you work, and a look that fails, such as one without a network, changes nothing.

### Turn updates off

To keep the version you have, set `MNEMIC_STUDIO_UPDATES` to `off` for your Windows account, then start Studio again:

```powershell no-run
[Environment]::SetEnvironmentVariable('MNEMIC_STUDIO_UPDATES', 'off', 'User')
```

Studio then looks for no release and applies none it downloaded before. To turn updates off for every user of a computer, an administrator sets the variable with `'Machine'` in place of `'User'`. Remove the variable, or set it to `on`, to turn updates on again.

### Uninstall Studio

1. Open **Settings** > **Apps** > **Installed apps**.
2. Choose **...** beside **Mnemic Studio**, then **Uninstall**, and confirm.

The uninstall removes the program and its shortcuts. Your settings, recent servers and query history stay in `%LOCALAPPDATA%\Mnemic.Studio`, so an installation later finds them.

### Run Studio without installing it

Each release also has the archive `mnemic-studio-<version>-win-x64.zip`, a Studio that runs from a folder and never updates itself. A release's downloads are at `https://downloads.mnemic.io/studio/<version>/`:

1. Download the archive and the release's checksums, `SHA256SUMS`, and check the archive against them. These commands do it for version `1.0.1`:

   ```powershell no-run
   $version = '1.0.1'
   $release = "https://downloads.mnemic.io/studio/$version"
   $archive = "mnemic-studio-$version-win-x64.zip"
   Invoke-WebRequest "$release/$archive" -OutFile $archive
   Invoke-WebRequest "$release/SHA256SUMS" -OutFile SHA256SUMS
   $line = Get-Content SHA256SUMS | Where-Object { $_.EndsWith("  $archive") }
   (Get-FileHash $archive -Algorithm SHA256).Hash -eq $line.Split(' ')[0]
   ```

   It prints `True`. `False` means the download is damaged or is not the release's, so delete it and download it again.

2. Unpack the archive and start Studio:

   ```powershell no-run
   Expand-Archive $archive -DestinationPath .
   & ".\mnemic-studio-$version-win-x64\Mnemic.Studio.exe"
   ```

   Studio runs from the folder `mnemic-studio-<version>-win-x64` and brings the .NET runtime it needs. To move to a later release, download its archive.

### Details

- Studio's desktop application has the version of the Mnemic release it comes from, and works with any Mnemic 1.x server ([compatibility](compatibility.md#studio)). Each release's notes, such as those of [Mnemic 1.0.1](release-notes/1.0.1.md), say what it changes.
- The Setup installs Studio into `%LOCALAPPDATA%\MnemicStudio`, and each release's `SHA256SUMS` lists its checksum too.
- Studio writes what its updates did, including a look that failed, to `%LOCALAPPDATA%\velopack\velopack_MnemicStudio.log`.
- Studio reads its updates from `https://downloads.mnemic.io/studio/`, which holds `releases.win.json` and the packages it lists, and follows the latest release there.
- `MNEMIC_STUDIO_UPDATE_URL` points Studio at a mirror of the releases: an http or https URL of a folder that holds `releases.win.json` and the packages it lists, or the full path of such a folder. Any other value makes Studio look nowhere.
- `MNEMIC_STUDIO_UPDATES` keeps updates on only while it is unset, empty or `on`, so any other value turns them off.

## Open the Studio the server serves

1. Open `https://127.0.0.1:5152` in your browser.

2. The browser warns that the connection is not private, as `NET::ERR_CERT_AUTHORITY_INVALID` in Edge and Chrome, because no authority it trusts issued the server's own certificate.

3. Check that the certificate is your server's before you go on. Its fingerprint is the SHA-256 of its public key, which the server logs ([certificate fingerprints](security.md#certificate-fingerprints)). In Edge and Chrome, choose **Not secure** in the address bar and open the certificate. Under **SHA-256 Fingerprints**, the digits beside **Public Key** must be those after `certificate fingerprint` in `docker logs mnemic`, in either case.

4. Once the fingerprint matches, go on to the page through the warning's advanced options.

5. Check it worked. Studio opens and says `Connect to a server to begin: Connect on the toolbar, or Ctrl+O.`

In a terminal with OpenSSL, such as Git Bash on Windows, the same check prints the fingerprint itself:

```bash
openssl s_client -connect 127.0.0.1:5152 </dev/null 2>/dev/null \
  | openssl x509 \
    -pubkey \
    -noout \
  | openssl pkey \
    -pubin \
    -outform der \
  | openssl dgst -sha256
```

OpenSSL prints it in lower case, such as `SHA2-256(stdin)= 633b852a…`.

### Details

- With TLS on, the server serves Studio over HTTPS on port `5152` at the address it listens on, under its own certificate. A renewal or a rotation reaches Studio at once, so the browser and the clients trust one fingerprint.
- A certificate your browser trusts, as with `MNEMIC_TLS=file` and a certificate an authority issued, opens Studio without a warning ([use a certificate of your own](installation.md#use-a-certificate-of-your-own)).
- With TLS off, the server serves Studio over plain HTTP on `127.0.0.1` only, which a browser outside the container cannot reach.
- `MNEMIC_STUDIO=off` turns Studio off, and `MNEMIC_STUDIO_URLS` names other listeners ([configuration](configuration.md#standalone-server-environment)).
- A restart of the server signs every browser out of Studio.
- Studio connects to its server as you, at `127.0.0.1` when the server listens on every address, as in the container, and otherwise at the one address it listens on. With `MNEMIC_TLS_CLIENT_CA_FILE` set, that connection presents the client certificate the server issued for the clients it hosts, which the server admits in every mode of mutual TLS, and Studio's listener asks your browser for one the server's authorities issued. A plain HTTP listener in `MNEMIC_STUDIO_URLS` then stops the server's start, since a browser presents a certificate only over HTTPS.

## Connect to a server

### In the Studio the server serves

The Studio a server serves connects to that server and no other. To work with other servers, install the [desktop application](#get-studio).

1. Choose **Connect** on the toolbar, or press Ctrl+O. The dialog names the server that serves Studio, as `127.0.0.1:5150` in the container.
2. Enter your login and password, such as `sa` and the password the container was started with, and choose **Connect**.
3. Check it worked. The Object Explorer on the left shows the server as `sa@127.0.0.1:5150`, with its databases under it.

### In the desktop application

1. Choose **Connect** on the toolbar, or press Ctrl+O.
2. Paste a connection URL, such as the quickstart's `MNEMIC_URL`, into **Connection URL**. Studio fills in the host, the port, the login and the certificate's fingerprint from it, and moves its password into the masked **Password** field, so the URL field is empty again.
3. Or fill in the fields yourself: **Host**, **Port**, **Login** and **Password**. Keep **Use TLS** on, choose **When it has this fingerprint**, and paste the fingerprint from the server's log into **Certificate fingerprint**.
4. Choose **Connect**. Studio connects to the server itself, so open the URL's database from the Object Explorer. The URL's `set.` parameters fill no field: Studio's session starts with the server's values.

The desktop application lists the servers you connected to under **Recent servers**, and can keep their passwords in your Windows account (**Remember password**). For a server that asks for a client certificate, pick one of yours under **Client certificate**.

If the connection fails, see [TLS connection fails](troubleshooting.md#tls-connection-fails) and [authentication fails](troubleshooting.md#authentication-fails).

## Run a statement

1. In the Object Explorer, select the database, such as `shop`, and choose **New Query** on the toolbar, or press Ctrl+N.
2. Type one or more statements, each ending with `;`:

   ```sql
   FROM [Shop].[Products] ORDER BY [Sku] SELECT [Sku], [Name], [Price];
   ```

3. Choose **Run**, or press F5 or Ctrl+E. Studio runs the selected text, or the whole query when nothing is selected.
4. Check it worked. The rows show in a grid on the **Results** tab under the query. The **Messages** tab holds what each statement said, such as `1 document affected`.

A statement about the server, such as `CREATE USER`, `BACKUP SERVER` or `ALTER SERVER ROTATE CERTIFICATE`, runs in a query on any database. **History** on the query's toolbar lists the scripts you ran on the server, with each password masked as `'***'`.

## Bind a query's parameters

A statement that reads `@name` parameters runs once you give each a type and a value ([parameters](MqlReference/parameters.md)).

1. In a query on `shop`, type a statement with a parameter:

   ```sql
   FROM [Shop].[Products] WHERE [Price] < @maxPrice ORDER BY [Sku] SELECT [Sku], [Name], [Price];
   ```

2. Choose **Parameters (1)** on the query's toolbar. A row for `@maxPrice` opens under the toolbar, with its type, its value and **NULL**.
3. Pick the type, such as `DECIMAL`, and enter the value, such as `1000`.
4. Choose **Run**. The grid shows `CMP-1102` and `HOM-3002`, the two products under 1000.

A run whose parameter has no value runs nothing, and its **Messages** tab names that parameter. **Parameters** hides the row again, and the values stay.

## Complete and check a statement as you type

While you type, the editor offers what can come next at the caret, such as a keyword, a function or a collection of the database. Press Ctrl+Space to ask for them at once. Studio asks the server with [`COMPLETE`](MqlReference/editor-assistance.md#complete), so they follow the grammar of the server's plugins and the names the database holds.

When you pause, the editor underlines what does not parse, as the server's [`VALIDATE`](MqlReference/editor-assistance.md#validate) reads it. The underline marks syntax only: a statement that parses can still fail when it runs, such as on a collection the database does not have.

## Export rows to a file

1. Open the rows. Double-click a collection in the Object Explorer, such as **Products** under `shop`, **Shop** and **Collections**, or run a query that returns rows.
2. Choose **Export** on the collection tab's toolbar, or **Export All Rows…** on a row's context menu in a query's results.
3. Under **Format**, pick **CSV** for a spreadsheet, **JSON** for one array of an object per row, or **NDJSON** for one object per line. Choose **Export**.
4. Check it worked. The dialog says `Exported`, and `Wrote` followed by the number of rows and the file. The desktop application asks where to save the file first, and a browser downloads it.

Studio exports every row, not only the page the grid shows. It reads rows in their order in parts, inside one serializable transaction, and says so when something wrote them meanwhile. You then keep the file or export again.

## Follow a reference

A field that refers to another document, such as an order's `CustomerId`, opens that document beside the one you read.

1. Double-click **Orders** in the Object Explorer, under `shop`, **Shop** and **Collections**. Its rows open in a tab.
2. Select the first order and choose **Open** on the tab's toolbar. The order opens in the **Documents** drawer beside the rows.
3. Choose the link icon beside `CustomerId`, whose tooltip says `Go to CustomerId — Customers 1`.
4. Check it worked. The drawer opens a tab for the customer, `Customers Id 1`, whose `Name` is `Ada Lindqvist`, and says `Opened from Orders`.

A query's results follow a reference the same way: open a row with a double-click, and its documents open in the query's drawer.

## Add the index a plan suggests

1. In a query on `shop`, type a statement that filters on a field no index covers:

   ```sql
   FROM [Shop].[Customers] WHERE [Country] = 'SE';
   ```

2. Choose **Explain** on the query's toolbar. The plan opens in a tab without running the statement, and its `FullScan` node says that it suggests an index.
3. In the drawer beside the plan, choose **Add Index…** under the suggested index on `Country`. The index dialog opens on `[Shop].[Customers]` with `Country` checked.
4. Choose **Build**. The server builds the index online while writers keep writing ([CREATE INDEX](MqlReference/indexes.md)).
5. Check it worked. The plan is read again, and its node now reads the index on `Country`.

While a migration of the database is drafted, **Add Index…** adds the index to the migration instead, which builds it when the migration is committed.

To take the index off `shop` again, choose **View Schema** on the context menu of **Customers**, then **Edit Schema**. On the indexes tab, select the index on `Country`, choose **Drop**, then **Review…** and **Commit** on the migration bar.

## See the statements Studio sends

Studio does everything with MQL, and its MQL log shows each statement as it was sent on a server connection.

1. Choose **MQL Log** on the **View** menu, or on the server's context menu in the Object Explorer. The log opens in a tab, newest statement first, with the database each went to, or the server.
2. Select a statement. It shows below the table in full, with its parameters and the request options sent beside it.
3. Choose **Copy**, **Copy with Parameters** or **Open in a Query** to run it again. **Copy All** on the toolbar copies every statement the log shows.

The log masks credentials before it keeps a statement. Check **Completion and checks** to show the `COMPLETE` and `VALIDATE` requests the editor sends as you type.

## Watch a collection's changes

Studio subscribes to a collection's changes and lists each one as it commits ([subscriptions](MqlReference/subscriptions.md)).

1. In the Object Explorer, under `shop`, **Shop** and **Collections**, choose **Watch Changes…** on the context menu of **Products**.
2. Keep **Every change to a collection** under **Watch**. The dialog shows the statement it sends, `SUBSCRIBE TO [Shop].[Products]`. Choose **Watch**.
3. The database's live feed opens in a tab, `shop · Live Feed`, and lists the watch as `Live`. In a query on `shop`, change a product's stock and put it back:

   ```sql
   UPDATE [Shop].[Products] SET ([Stock]: [Stock] - 1) WHERE [Sku] = 'ELE-2001';
   UPDATE [Shop].[Products] SET ([Stock]: [Stock] + 1) WHERE [Sku] = 'ELE-2001';
   ```

4. Check it worked. Back on the live feed, two rows say `Update`, `[Shop].[Products]` and `ELE-2001`.

**Live Feed** on a database's context menu opens the feed without a watch. **Watch…** on its toolbar adds one: a document by its key, a document and what it refers to, the changes a filter matches, or a plugin's channel. **Stop** ends a watch.

## Create a user

Create a user for each application, with only the roles it needs ([users and roles](MqlReference/auth-admin.md)).

1. In the Object Explorer, open the server's **Security** node and double-click **Users**. The **Users** tab lists the server's users.
2. Choose **New User…** on the tab's toolbar, enter the name, such as `app`, and its password twice, and choose **Create**. The tab selects the new user.
3. Under **Roles** on the right, choose **Grant Role…**. Pick the role, such as **Writer**, choose **On one database**, pick the database, such as `shop`, and choose **Grant**.
4. Check it worked. The user's row shows `Writer on shop` under **Roles**.

The same in MQL is `CREATE USER [app] WITH PASSWORD '…'` and `GRANT [Writer] TO [app] ON DATABASE shop`, run in a query.

## Create a role that watches the server

A role that carries a server permission lets a user watch or run the whole server without signing in as `sa` ([server permissions](MqlReference/auth-admin.md#server-permissions)). Only `sa` creates, changes and grants such a role.

1. In the Object Explorer, open **Security** under the server and double-click **Roles**. The **Roles** tab lists the server's roles, with a column for each permission.
2. Choose **New Role…** on the tab's toolbar and enter the name, such as `Monitoring`. Under **Server**, check **Server monitor**, and choose **Create**. **Server operator** also resumes the server's health and tunes admission and slow queries, and includes **Server monitor**.
3. On the **Users** tab, select the user, such as `app`, and choose **Grant Role…** under **Roles**. Pick `Monitoring` and choose **Grant**. A role that carries a server permission is granted on every database only, so **On one database** is off.
4. Check it worked. On the **Roles** tab, the role's row has a check under **Server monitor**. On the **Users** tab, the user's row shows `Monitoring` under **Roles**.

A user who holds `Monitoring` and no grant on a database sees every connection on the **Sessions** tab ([see who is connected](#see-who-is-connected-and-what-the-audit-holds)) and reads no database's data. They see each database's running statements, transactions and locks without their text, keys or values, and its health by its faults' codes.

The same in MQL is `CREATE ROLE [Monitoring] WITH (SERVER_MONITOR: TRUE)` and `GRANT [Monitoring] TO [app]`. **Edit…** on the **Roles** tab changes which server permissions a role carries. Studio shows no server permission for a server of a release without them.

Signed in as another user, Studio turns off what only `sa` may do, and the drawer or the dialog says why. The **Server** checks are off. So are **Edit…**, **Delete** and **Grant** for a role that carries a server permission. For a user who holds one, **Password…**, **Enable** or **Disable**, **Delete** and the role's **×** are off too.

## Change a user's password, sign-in or account

The toolbar of the **Users** tab acts on the user you select ([users and roles](MqlReference/auth-admin.md)).

1. In the Object Explorer, open the server's **Security** node and double-click **Users**. Choose **New User…** and create a user to practise on, such as `clerk`, as in [create a user](#create-a-user). The tab selects it.
2. To set its password, choose **Password…**, enter the new password twice and choose **Set Password**. Sessions the user has open stay open, and it signs in with the new password from then on.
3. To stop it signing in, choose **Disable**. Its row says `Disabled` under **Sign-in**, and **Enable** in the same place lets it sign in again.
4. To delete it, choose **Delete**, and **Delete** again to confirm. Its open sessions stay until they close.

`sa` is never disabled or deleted, so **Disable** and **Delete** are off when you select it.

## See who is connected and what the audit holds

1. In the Object Explorer, open the server's **Security** node and double-click **Sessions**. The tab lists every connection to the server, Studio's own among them, with its user, its database or `Server`, its address, and when it connected and was last active.
2. Double-click **Audit**. The tab lists the authorization decisions the server recorded, newest first: when, who, whether it allowed or denied the statement and why, the database and the statement, its passwords masked.

The audit holds entries only while the server's audit mode is on, and otherwise says `No entries. The server records authorization decisions while its audit mode is on.` ([audit](security.md#audit)). **Refresh** on each tab reads it again.

## Create a database

1. Choose **File**, then **New Database…**, or **New Database…** on the server's context menu in the Object Explorer.
2. Enter its name, such as `practice`, and choose **Create**.
3. Check it worked. The Object Explorer lists `practice` under the server and selects it.

The same in MQL is `CREATE DATABASE [practice]` ([databases](MqlReference/databases.md)). **Drop Database…** on the database's context menu drops it again, with everything in it, after asking.

## Back up a database

1. On the database's context menu in the Object Explorer, choose **Back Up…**.
2. Enter the file on the server to write, such as `/backups/shop.mnemic` in the container, and choose **Back Up**. The database goes on serving while the server copies it.
3. Check it worked. The dialog says `Backed up` and `The server wrote /backups/shop.mnemic, as of commit`, followed by the commit the backup holds the database as of.

The dialog starts from a file name of the database and the time. A relative name is under the server's working folder, which the container's user cannot write, so give a path in `/backups`. A folder the server's user cannot write fails with [`BACKUP_DIRECTORY_UNWRITABLE`](MqlReference/errors.md#backup_directory_unwritable).

Copy the backup and its manifest, `shop.mnemic.manifest.json`, off the server's host ([back up and restore](backup-restore.md)). A server with an archive key, `MNEMIC_ARCHIVE_KEY_FILE`, seals every backup it writes under that key. A backup to a folder that does not exist fails with [`BACKUP_DIRECTORY_NOT_FOUND`](MqlReference/errors.md#backup_directory_not_found).

## Back up the server's identity

The server's identity is its users, roles, grants, TLS key and the catalog of its databases. Back it up beside the databases:

1. In a query on any database, run:

   ```sql
   BACKUP SERVER TO '/backups/server.mnemic';
   ```

2. Check it worked. The grid on **Results** shows the file in `Destination`.

The file holds the TLS private key and the password hashes. A server with an archive key seals it under that key, and a server without one writes it unsealed and logs a warning ([server identity](MqlReference/maintenance.md#backup-server)).

## Restore a database

> [!CAUTION]
> A restore replaces the database's data with the backup's, and the reopen ends every session connected to it. Writes made after the backup are lost.

1. On the database's context menu, choose **Restore…**.
2. Enter the backup, such as `/backups/shop.mnemic`, keep **The backup as it was taken**, and choose **Stage Restore**. The server checks the backup against its manifest and stages it, and the database goes on serving as it is.
3. Choose **Reopen Now…**. The dialog lists the sessions the reopen ends, Studio's own among them. Choose **Reopen Database**, which puts the staged backup in place.
4. Check it worked. The dialog says `Restored` and `shop opened again on the restored data.`

To restore to a point in time instead, choose **A point in time, replaying the WAL archive** in step 2 ([back up and restore](backup-restore.md)).

## Check a database's pages

1. On the database's context menu, choose **Verify…**. The dialog says what it checks and the statement it runs, `VERIFY DATABASE`.
2. Choose **Verify**. Queries and writes go on meanwhile.
3. Check it worked. The dialog says `No corruption found` and how many pages it checked ([verify a database](MqlReference/maintenance.md#verify-database)). When a migration is open, it says which collections it could not check. Commit or abort the migration, and verify the database again.

A corrupt page is counted, and the server quarantines the part of the database it belongs to ([health](MqlReference/health.md)). A damaged index is counted too, and the database keeps serving ([build it again](troubleshooting.md#verify-database-reports-a-damaged-index)).

## Defragment and shrink a database

Defragment reclaims the space deleted and updated documents left inside the file, and shrink returns free space to the file system ([maintenance](MqlReference/maintenance.md)). Queries and writes go on during both.

1. On the database's context menu, choose **Defragment…**. Keep **Until no reclaimable space is left**, or pick **One bounded pass** to limit the work, and choose **Defragment**. The dialog says `Defragmentation complete.`
2. On the same menu, choose **Shrink…** and then **Shrink**. The dialog says `Shrink complete.`

## See the WAL archive and the migration history

- **WAL Archive** on a database's context menu shows its archive in a tab, `WAL Archive of shop`: whether archiving is on, how far the archive reaches, its health and what it retains. A database without an archive says `Archiving is off` ([WAL archiving](wal-archiving-pitr.md)).
- **Migration History** on the same menu lists the database's migrations in a tab, `Migration History of shop`. Each has the schema level it moved the database to and the statements it ran, such as the sample database's `CREATE COLLECTION [Shop].[Products]` ([migrations](MqlReference/migrations.md)).

## Restore the server's identity

> [!CAUTION]
> At the next start the backed-up users, roles, grants, TLS key and database catalog replace the server's current ones.

1. In a query, run:

   ```sql
   RESTORE SERVER FROM '/backups/server.mnemic' VERIFY;
   ```

   The **Messages** tab says that the backup is verified and staged for restore, and that it takes effect when the server restarts.

2. Restart the server, such as with `docker restart mnemic`. The Studio the server serves restarts with it, so once the server has started again, a few seconds later, reload the page and connect again.
3. Check it worked. The **Users** tab under **Security** lists the backup's users.

The server presents the backed-up certificate again, so the browser and the clients keep the fingerprint they trusted when the backup was taken.

## Rotate the certificate's key

Rotate the key of the certificate the server made for itself when the key may have leaked. Every client that trusts the server by its fingerprint then needs the new one.

1. In a query, run:

   ```sql
   ALTER SERVER ROTATE CERTIFICATE;
   ```

2. Check it worked. The grid on **Results** shows the old fingerprint in `PreviousFingerprint` and the new one in `Fingerprint`.
3. Put the new fingerprint in each client's URL.

The Studio the server serves trusts the new certificate by itself, so its connection goes on. It also serves its page under the new certificate, so the browser warns again the next time you open the page. Check the certificate as in [Open the Studio the server serves](#open-the-studio-the-server-serves), but against the new fingerprint. The grid shortens it, so read it in full in the server's log, after `is replaced by` on the line that starts `Rotated the server certificate to a new key`. The line `certificate fingerprint` that the server logged at its start still names the old one.

The desktop application keeps trusting the fingerprint you gave it. Disconnect from the server on its context menu in the Object Explorer, and connect again with the new fingerprint. Until then its sessions fail with `The server's certificate does not have this fingerprint.`

A server that presents a certificate of its operator's, with `MNEMIC_TLS=file`, refuses the statement with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](MqlReference/errors.md#object_not_in_prerequisite_state) ([certificate fingerprints](security.md#certificate-fingerprints)).

## Browse a document's versions

A temporal collection keeps every version of a document, such as each product's price in `[Shop].[Prices]` ([temporal collections](MqlReference/temporal.md)).

1. In the Object Explorer, open `shop`, then **Shop**, then **Collections**, and double-click **Prices**. Its rows open in a tab.
2. Select the row of `ELE-2001`, and choose **Open** on the tab's toolbar. The document opens in a drawer beside the rows.
3. Pick a version under **Version**, or on the timeline below it. The form shows that version's values, and under each changed field what the version it is compared with held, such as `Rev 1 had 2690`.

What you can do depends on the version you picked:

- A past version offers **Correct**, which replaces it, and **Restore**, which brings its values back as a new version from now.
- The current version offers **Edit**, whose changes take effect now or from a time you choose, and **End**, which ends it.
- A scheduled version offers **Edit**, **Move** to another start, and **Cancel version**.

## Change the schema through a migration

Studio drafts schema changes and runs them as one migration, which commits them together ([migrations](MqlReference/migrations.md)). These steps practise on a database of their own, `notes`, so the sample database stays as the client guides show it.

1. On the server's context menu in the Object Explorer, choose **New Database…**. Name the database `notes` and choose **Create**.
2. On the context menu of `notes`, choose **Begin Migration**. A bar above the tabs says `Migration of notes`.
3. On the context menu of `notes`, choose **New Collection**. Its schema opens in a tab: enter `Notes` under **Schema** and `Entries` under **Name**.
4. Choose **Add Field…**, name the field `Title`, keep its type, `STRING`, check **Primary key**, and choose **Add**. Add a second field, `Body`, the same way without **Primary key**. The table marks both as `New`.
5. Choose **Review…** on the migration bar. The dialog lists the statements the migration runs, here `CREATE COLLECTION [Notes].[Entries]` between `BEGIN MIGRATION 0` and `COMMIT MIGRATION`. Choose **Commit**.
6. Check it worked. The bar is gone, and the Object Explorer lists **Entries** under `notes`, **Notes** and **Collections**.

Until the commit, nothing reaches the server: **Discard** on the bar forgets the draft.

To change a collection that exists, choose **View Schema** on its context menu, then **Edit Schema** in the tab, which begins a migration of its database. **Add Field…**, **Drop** and the field's properties then change it, and **Review…** and **Commit** run the migration. A field added to a collection that holds documents allows NULL, unless you give it a value for the documents that exist.

To remove the practice database with everything in it, choose **Drop Database…** on its context menu, and **Drop Database** again to confirm. A drop cannot be undone.

## See also

- [The shell](shell.md) — run the same statements in a terminal or a script.
- [Back up and restore](backup-restore.md) — backups, restores and recovery to a point in time.
- [Users and roles](MqlReference/auth-admin.md) — `CREATE USER`, `GRANT` and the built-in roles.
- [Security](security.md) — certificate fingerprints and mutual TLS.
- [Installation](installation.md) — the server's image and its ports.

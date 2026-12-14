# Website statistics

## Local preview

Start Wrangler from the repository root. Wrangler stores the daily totals on this Mac in the ignored local state directory. Test runs use separate temporary directories.

~~~sh
python3 Website/build.py
WRANGLER_SEND_METRICS=false wrangler dev --local --ip 127.0.0.1 --port 8799 --var LOCAL_REPORT:1 --config Website/wrangler.jsonc
~~~

Open [the report](http://127.0.0.1:8799/_stats). Select today, 7 days, 30 days or 90 days. Dates use Coordinated Universal Time (UTC). Reload for new totals. The daily chart also shows the total number of downloads started since tracking began.

The default build includes Cut 3 and downloadable example files. Use `python3 Website/build.py --local-app` to add a private Mac installer. A plain build removes the development installer and restores Cut 3 after any alternate `--local-film` preview.

See [the release guide](../Release/README.md) to preview the notarized installer. In this preview only, the Worker checks the file and returns a local redirect to the installer server. A successful redirect counts as a start. Production streams the response from the specified GitHub release. Keep both LOCAL_DOWNLOAD and LOCAL_REPORT out of the production configuration.

## How to read the report

- **Installer responses** count full HTTP 200 GET responses for the Mac disk image. A direct link counts. A repeat request can count again. Partial requests, checksums, prefetch requests, missing files and metadata checks are excluded. A dropped connection after the server starts a transfer can still count. The site cannot verify a saved file or installation.
- **Homepage views** count page loads visible to a browser with event reporting enabled. Reloading starts a new visit. No person or device has an identifier.
- **Mac download clicks** count the first click per homepage load. View to click divides those clicks by homepage views.
- The ordered path follows a view, film playback, the end of the film and a subsequent Mac download click on the same page. Percentages for each step use all homepage views. Visitors can skip the film and still download the app.
- A click after starting the film also counts if the viewer closed the film early. Film completion divides end events by starts. A viewer can skip to the end. Replays do not add another visit.
- Events use their arrival day. Midnight, blockers, automated requests and network failures can affect ratios. This is an estimate of site use. Browser events are untrusted and cannot increment the installer counter.

## Data and access

The Worker stores only UTC day, event name and integer total in a SQLite Durable Object. This database retains totals until removed. There is no visitor table. A browser remembers the current steps only while the page is open. The client checks Global Privacy Control and Do Not Track. The server also checks their headers. File delivery counts are independent of the browser events. The offline HTML version omits analytics. No Mac app telemetry is necessary.

Use LOCAL_REPORT only on a local loopback server. On a future hosted deployment, omit LOCAL_REPORT. The report stays closed until an operator sets REPORT_PASSWORD as a Worker secret. Use a random ASCII password with at least 24 characters and HTTPS. The username is admin. Never put credentials in the URL, client code or repository. Review platform log settings and privacy disclosures before launch. Local counts do not transfer to the hosted service.

## Checks

~~~sh
node --test Website/*.test.cjs
python3 Website/test_metrics.py
python3 Website/check.py
~~~

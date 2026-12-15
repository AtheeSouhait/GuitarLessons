# Direct downloads for Apple silicon

Use an Apple silicon Mac with Xcode, npm, uv, the required model and a guitar sound bank with distribution rights. The development build stays separate. Release builds need a fresh build/distribution directory. Keep signing credentials in Keychain. Run these commands from the repository root.

~~~sh
bash Release/tools.sh
bash build.sh --distribution
python3 Release/package.py --identity "$SIGNING_FINGERPRINT" --team "$DEVELOPER_TEAM"
NOTARY_PROFILE="$PROFILE" bash Release/notarize.sh Guitar-Lessons-0.18-arm64.dmg
~~~

The profile is the name of an existing notarytool Keychain entry. To resume a submitted request, set SUBMISSION_ID from the submission receipt. Do not submit it twice. The final checksum applies after stapling. Check the disk image on a second Mac before publication. A successful Apple check does not determine distribution rights.

Release/check.py uses synthetic data, the bundled tools and a temporary home. It does not send a recording to OpenAI or download a song. Verify account access and transcription quality separately.

The app ships the Python packages listed in python-requirements.txt, Node.js, native peer modules and dynamically linked FFmpeg libraries. The media build uses unmodified upstream source and the LGPL configuration in media.sh. Retain the exact source archive, build script and licensing information with the release materials. Audit all third-party notices and verify media rights before publishing the disk image.

## Update signing

Distribution builds use a pinned Sparkle 2 framework. The distribution build checks the download checksum before extracting it. Keep the private signing key in the release Mac's Keychain under the account `com.eranshir.GuitarLessons`. Keep a secure backup outside the repository. Never publish the private key. The public key in build.sh must match the output of the following command.

~~~sh
build/update/sdk/bin/generate_keys --account com.eranshir.GuitarLessons -p
~~~

Increment both the integer build number and the display version for each public release. Write a matching `Release/<version>.md`. Put the highlights in the first bullet list with no blank lines between items. The website uses that list on `/release-notes/#v<version>`. Add the version, publication date and headline at the top of `Website/releases.json`. The public build checks that the newest entry matches the download.

The website release build uses the final stapled disk image to generate and verify appcast.xml. Keep its bytes unchanged. Upload the matching image to the GitHub release before deploying the website. Verify the live feed with `sign_update --account com.eranshir.GuitarLessons --verify appcast.xml` and check for updates from a previous build. A fork needs its own bundle identifier, signing key, feed and download URLs.

## Check the mounted application

Use a temporary mount point and pass the absolute path to the mounted app. Run the checks before detaching the volume. The audit scans for local paths, database headers, selected secret patterns and minimum system versions. It does not certify that the app contains no sensitive data. The test runner creates synthetic video inputs with the desktop FFmpeg generator. All lesson processing uses the tools from the mounted release. Network replies are simulated.

~~~sh
python3 Release/audit.py "$MOUNT/Guitar Lessons.app"
python3 Release/test_installed.py "$MOUNT/Guitar Lessons.app"
~~~

## Verify the local download

Run the following commands from the project root. Use Python 3.11 or later. The site builder compares the checksum with the file, validates the Apple ticket and team, mounts the disk image read-only and checks the signed app and bundled tools. Keep the disk image unmounted when starting the build.

~~~sh
python3 Website/build.py --signed-app build/signed/Guitar-Lessons-0.18-arm64.dmg
python3 Website/local_download.py
~~~

Start the local website in a second terminal. The local transfer server serves one file. Restart it after replacing the disk image. Local report access is limited to this Mac.

~~~sh
ulimit -n 512
WRANGLER_SEND_METRICS=false wrangler dev --local --ip 127.0.0.1 --port 8799 --var LOCAL_REPORT:1 --var LOCAL_DOWNLOAD:1 --config Website/wrangler.jsonc
~~~

Check a full download, a partial transfer, the checksum and Gatekeeper. The local server uses a redirect for the large binary. Production streams it through the Worker.

## Domain and publication

The domain configuration in Website/domain serves empty 404 responses at both hostnames. It includes no website files, credentials or counters. The website release configuration replaces that Worker. Use it only after approval. Check the Cloudflare account before a change.

Prepare a fresh build/PublicWebsite directory. This command packages no installer and publishes nothing.

~~~sh
python3 Website/build.py --github-release build/signed/Guitar-Lessons-0.18-arm64.dmg
WRANGLER_SEND_METRICS=false wrangler deploy --dry-run --config Website/wrangler.release.jsonc
~~~

Check the policy pages and contact addresses before deployment. Keep the report closed until REPORT_PASSWORD is set through the Cloudflare secret manager. See [report setup](../Website/REPORT.md). Omit all local overrides.

For publication, use the tested GitHub release tag v0.18 and its exact disk image and checksum filenames. Download the published GitHub file and verify the digest, Apple signature and ticket before enabling the website. The Worker accepts only the version in download.json. It checks size and content type and streams the result. Validate the digest of the full public transfer separately. Test both hostnames, encrypted connections, resumed transfers, anonymous report denial and authorized report access. Verify that a normal download increments the report once.

For a faulty release, close the download and withdraw the GitHub asset. Restore a verified prior Worker version and matching installer when available. Preserve the counters and avoid deleting the storage binding. Check direct download URLs as well as the buttons. A withdrawn download cannot recall previously installed copies.

## Third-party review

Place the Python source archives for PyGuitarPro 0.11 and certifi 2026.11.20 from PyPI in build/release-tools/license-inputs. Retain the FFmpeg source archive from the tools build. With the final installer mounted, run the following command.

~~~sh
python3 Release/notices.py "$MOUNT/Guitar Lessons.app" build/signed/Guitar-Lessons-Third-Party-0.18.zip
~~~

This script verifies the source archive checksums, matches the alphaTab package to the mounted application and collects notices. It flags packages without a separate notice file. Review the output and source availability before publishing it with the installer.

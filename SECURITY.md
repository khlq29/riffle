# Security policy

## Supported versions

Only the latest release of Riffle gets fixes. To update, run the install command in the README again, or download the newest Riffle.dmg from [Releases](https://github.com/khlq29/riffle/releases/latest).

## Reporting a problem

Please don't report a security problem in a public issue. Report it privately instead: on the repository's **Security** tab, click **Report a vulnerability**, or go straight to [this form](https://github.com/khlq29/riffle/security/advisories/new). Only the maintainer can see the report.

Please include:

- what the problem is and what someone could do with it
- the steps to reproduce it, and a sample file if one is needed
- your Riffle version (Riffle > About Riffle) and your macOS version

You'll get a reply within a week. Once a fix is released, the report can be made public, with credit to you if you'd like.

## What Riffle does

Riffle reads the photo or video you open and the others in the same folder. It never goes online, and it collects nothing. It changes nothing by itself: it moves a file to the Trash or sets your desktop picture only when you choose that.

The install command downloads Riffle.zip from this repository's latest release and checks it against the SHA-256 checksum published with that release before installing. That catches a damaged download, not a tampered release. Riffle isn't notarized by Apple.

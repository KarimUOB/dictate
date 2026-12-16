# Security policy

## Supported versions

Only the latest release is supported. Please update before reporting.

## Reporting a vulnerability

Report it privately through GitHub: open this repository's **Security** tab and choose **Report a vulnerability**. Please don't open a public issue for it.

## What is worth reporting

Dictate holds Accessibility and Input Monitoring permissions, so anything that lets another process or a web page abuse them matters. In particular:

- reading or sending text it shouldn't: the text near the cursor that app context reads when the user turns it on, or dictated text reaching the log or the network;
- the history and settings stored as plain files under `~/Library/Application Support/Dictate/`, such as another user or process reading them, or a crafted file causing code execution;
- the script hook the user configures running something the user didn't set, or running with input an attacker controls;
- the update path: Dictate updates through Sparkle with EdDSA-signed updates, so anything that lets an unsigned or tampered update install is in scope.

Bugs that need an attacker who already has your account's full control are generally out of scope.

# Google Home

Log bottles, diapers and sleep by talking to a Google speaker.

Google Home can't pass a free-form sentence on to another app. Instead each child shows up as a
few smart home devices, and you use the phrases Google has for those:

| Say                                              | What happens                                 |
| ------------------------------------------------ | -------------------------------------------- |
| "Start Astrid's sleep"                           | Starts the sleep timer                       |
| "Stop Astrid's sleep"                            | Stops it                                     |
| "Is Astrid's sleep running?"                     | Tells you whether the timer is on            |
| "Dispense 150 ml of milk from Astrid's bottle"   | Logs a 150 ml bottle, contents left unset    |
| "Dispense 4 ounces of formula from Astrid's bottle" | Logs a formula bottle                     |
| "Activate Astrid's wet diaper" (or mixed, or poo) | Logs that diaper                            |

These phrases follow Google's documentation for the `StartStop`, `Dispense` and `Scene` traits. How well a
given speaker understands them, especially one running Gemini for Home, is up to Google.

### Saying "record" instead

A bottle in Trygg is what the baby drank, but Google has no trait for that: `Dispense` is the only
one that carries an amount in millilitres, so that is the word it goes by.

Each diaper also has its sentence as a nickname, such as "Record a wet diaper for Astrid". Google may
match it as it is. Where it doesn't, and for bottles and sleep, make an automation in the Google Home
app with a "Hey Google" starter and a "Hey Google" command as its action:

| When you say                          | Command                                        |
| ------------------------------------- | ---------------------------------------------- |
| "Record 150 ml of milk for Astrid"    | "Dispense 150 ml of milk from Astrid's bottle" |
| "Record a wet diaper for Astrid"      | "Activate Astrid's wet diaper"                 |
| "Start sleep for Astrid"              | "Start Astrid's sleep"                         |

We know of no way to put a changing number in an automation's phrase, so a bottle needs one per amount.

- Amounts can be in millilitres or ounces, from 2 to 500 ml. Without an amount nothing is logged.
- Entries are credited to "Google Home", not to a caregiver. Anyone the speaker listens to can log.
- You only get devices for children you can log for, and only for what the child tracks. Roles are
  checked on every command.

## Setting it up

The integration is off until the server has all three of these:

| Variable                    | What                                                          |
| --------------------------- | ------------------------------------------------------------- |
| `GOOGLE_HOME_CLIENT_ID`     | Any name you choose for Google's side, e.g. `google-home`     |
| `GOOGLE_HOME_CLIENT_SECRET` | A long random string you generate, e.g. `openssl rand -hex 32` |
| `GOOGLE_HOME_PROJECT_ID`    | The project ID from the Google Home Developer Console         |

1. In the [Google Home Developer Console](https://console.home.google.com/), create a project and
   add a Cloud-to-cloud integration to it. Choose the Switch, Faucet and Scene device types.
2. Set the three variables as secrets on the server. The client ID and secret are yours to make up;
   they only have to match what you enter in the next step.
3. In the integration's settings, enter the client ID and secret, and these URLs:

   | Setting               | URL                                       |
   | --------------------- | ----------------------------------------- |
   | Authorization URL     | `https://<host>/google-home/authorize`    |
   | Token URL             | `https://<host>/google-home/token`        |
   | Cloud fulfillment URL | `https://<host>/google-home/fulfillment`  |

   Leave "transmit Client ID and secret via HTTP basic auth header" off.
4. In the Google Home app, signed in with the same Google account, add a "Works with Google"
   device, pick the integration, sign in to Trygg and choose **Agree and link**. If Trygg asks you
   to sign in, type the code from the email: opening the link instead may switch browsers and lose
   your place.

An integration that Google hasn't certified is only visible to members of its project. Other
families would need Google's certification.

After adding or renaming a child, say "sync my devices". To unlink, remove Trygg in the Google Home
app; its access stops at once.

## How it works

- `TryggWeb.GoogleHomeController` has the three URLs. Linking is the OAuth 2.0 authorization code
  flow, with codes and refresh tokens stored as hashes in `google_home_links`
  (`Trygg.GoogleHome`). Access tokens are signed, last an hour, and are checked against the link
  every time (`TryggWeb.GoogleHomeAuth`).
- `Trygg.GoogleHome.Fulfillment` answers Google's `SYNC`, `QUERY` and `EXECUTE` intents.
- The same bottle command in a request with the same `requestId` is logged once.
- Changes aren't pushed to Google (`willReportState` is false); it asks when it needs to know.

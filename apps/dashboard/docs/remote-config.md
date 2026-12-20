# Sending messages through Firebase Remote Config

If your app already reads its messages from Firebase Remote Config, the
dashboard can put the published messages there for you. It changes the value of
one parameter and leaves everything else in your Remote Config alone.

This is optional. Apps can also read messages straight from the dashboard.

> **How this was tested.** Automated tests run against a fake server that
> follows Google's public documentation. It has not been tried against a real
> Firebase project. Try it on a test project first.

## 1. Create a service account

The dashboard signs in to Google with a service account: an account for a
program instead of a person. Make one only for the dashboard. Do not reuse the
default Firebase Admin SDK account, because it can do far more than this needs.

1. Open the [Google Cloud console](https://console.cloud.google.com/) and choose
   your Firebase project.
2. Go to **IAM & Admin > Service Accounts** and choose **Create service
   account**. A name such as `iam-dashboard` is fine.
3. Give it one role: **Firebase Remote Config Admin**
   (`roles/cloudconfig.admin`). It allows reading and changing Remote Config and
   [nothing else](https://firebase.google.com/docs/projects/iam/roles-predefined-product).
4. Open the new account, then **Keys > Add key > Create new key > JSON**. Your
   browser downloads the key file.
5. Check that the **Firebase Remote Config API** is turned on under
   **APIs & Services** for the project.

The role covers the whole project. Google has no role for a single parameter.

## 2. Put the key file on the server

Copy the file into the folder named by `IAM_FIREBASE_KEYS_DIR`. The default is
`firebase-keys` inside the data folder. The part before `.json` is the name you
will see in the dashboard, so `shop-production.json` shows up as
`shop-production`.

Only the user that runs the dashboard should be able to read it:

```sh
chmod 700 data/firebase-keys
chmod 600 data/firebase-keys/shop-production.json
```

Anyone who has this file can change your Remote Config:

- Never put it in Git, in a chat or in a ticket.
- Delete the copy in your downloads folder.
- If it may have leaked, delete the key in the Google Cloud console and create a
  new one. See [Google's advice](https://cloud.google.com/iam/docs/best-practices-for-managing-service-account-keys).

A key cannot be uploaded or downloaded through the dashboard. The browser only
ever sees its name and project id. Adding or replacing a file needs no restart.

If a key does not show up, check that:

- the file name ends in `.json` and does not start with a dot;
- the file is directly in the folder. A link works only if it points to a file
  inside that same folder;
- the user that runs the dashboard can read it;
- it is the unchanged file from Google, with `"type": "service_account"`.

## 3. Choose the parameter

Enter the parameter name your app reads, for example `in_app_messages`. Names
start with a letter or an underscore and have at most 256 characters.

| In Firebase now | What a push does |
|---|---|
| The parameter does not exist | Adds it at the top level, with type JSON |
| Type JSON or String | Changes its default value. It stays in its group, with its type and description |
| Default is "Use in-app default" | Replaces that with the messages |
| Type Boolean or Number | Refused, because it cannot hold messages |
| Default value belongs to an experiment, a rollout or a personalization | Refused, because replacing it [would stop or delete it](https://firebase.google.com/docs/remote-config/automate-rc) |

Everyone who has your app can read Remote Config values. Do not put secrets in
messages.

## 4. Preview, then push

**Preview** changes nothing. It reads your current Remote Config, makes the
change on a copy, and asks Google to check that copy. It shows:

- the value now and the value after the push;
- the group the parameter is in, if any;
- the conditions that have their own value for this parameter;
- how many characters all values use together, and the limit.

**Push** saves the change. Apps get it the next time they fetch Remote Config.
Firebase keeps earlier versions, so you can also roll back in the Firebase
console.

### Conditional values win

The dashboard sets only the **default value**. If the parameter also has a value
for a condition, such as "iOS users", the people who match it keep getting that
value and not the messages from the dashboard. The preview lists these
conditions. To send the same messages to everyone, remove the conditional values
in the Firebase console.

### When someone else changed Remote Config

Google gives every version of your Remote Config a tag. The push sends back the
tag from your preview. If anything in Remote Config changed since then, even
another parameter, nothing is saved and the dashboard asks you to open the
preview again. The dashboard never forces its version over someone else's.

### When the answer gets lost

If the connection breaks during a push, the dashboard cannot know whether Google
saved the change. It says so and does not try again by itself. Open the preview
again: if "now" and "after" are equal, the push went through.

## Limits

Firebase sets these limits for a whole project. The dashboard checks them before
it sends anything.

| What | Limit |
|---|---|
| All parameter values together, including conditional ones | 1,000,000 characters |
| Parameters | 3,000 |
| Parameter name | 256 characters |

Source: [Remote Config quotas and limits](https://firebase.google.com/docs/remote-config/quotas-limits).
Another Google page still mentions 2,000 parameters. If Google refuses the
change for any reason, the preview shows Google's own explanation.

Firebase does not say how it counts a character such as an emoji. The dashboard
counts most emoji as two, which is the careful choice.

## Problems

| What you see | What to do |
|---|---|
| Google refused access | Give the service account the **Firebase Remote Config Admin** role, and turn on the Firebase Remote Config API |
| Google did not accept the service account key | The key was deleted or turned off, or the server's clock is wrong |
| Google could not be reached | Allow the server to open `oauth2.googleapis.com` and `firebaseremoteconfig.googleapis.com` on port 443. It contacts no other address |
| Google is limiting requests | Wait a few minutes, then try again |
| Firebase refused the change | Read the reason behind it. It can be about another part of your Remote Config, because Google checks all of it |

Technical reference: [reading](https://firebase.google.com/docs/reference/remote-config/rest/v1/projects/getRemoteConfig)
and [updating](https://firebase.google.com/docs/reference/remote-config/rest/v1/projects/updateRemoteConfig)
the Remote Config template.

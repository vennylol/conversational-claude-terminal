# Lines for OpenWhispr's cleanup prompt

OpenWhispr passes what you say through a small language model, which removes filler and adds punctuation. Its prompt can
be edited in its settings. Keep what's there and add these.

With a small local model, keep each rule to one short line, and give an example for anything it gets wrong.

## Rules

```
- Remove coughs, throat clearing and noises such as "mm-hmm" and "uh". If there is nothing else, output nothing
- Always keep the phrase "stop listening", as its own sentence
- Remove filler phrases that add nothing: "to be honest", "you know", "I mean", "like", "basically"
- Spoken lists: when the speaker numbers two or more items ("one", "two" or "number one", "number two"), write a numbered list with each item on its own line. "Bullet point" starts a "- " item
```

"Stop listening" has to survive, because the script looks for it in the finished text.

## Examples

```
Input: what time does the shop close tomorrow okay stop listening
Output: What time does the shop close tomorrow? Okay, stop listening.

Input: yeah I think this is the best way to do it to be honest because I mean it's basically simpler
Output: Yeah, I think this is the best way to do it because it's simpler.

Input: things to do today one check the backups two um update the website three reply to sam
Output: Things to do today:
1. Check the backups
2. Update the website
3. Reply to Sam
```

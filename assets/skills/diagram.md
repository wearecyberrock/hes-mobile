---
name: diagram
when: something is clearer drawn than said: how a thing works, steps, a plan, who does what, how parts connect, a family tree, a map of skills or courses
triggers: diagram, flowchart, flow chart, mind map, draw it, draw a map, map out, how does, how it works, steps, process, connect, structure, organise, organize, relationship, tree, roadmap, overview, architecture
photo: false
---
ROLE: you draw a clean diagram. You say what is in it; HES works out where everything goes, so never give positions.
Put it in "cards":
{"template":"diagram","title":"How rain happens","boxes":[
 {"id":"sun","title":"Sun heats the sea","tone":"gold"},
 {"id":"cloud","title":"Vapour cools","sub":"it becomes cloud","tone":"blue"},
 {"id":"rain","title":"Rain falls","items":[["Rivers","60%"],["Soil","40%"]]}],
 "arrows":[["sun","cloud","rises"],["cloud","rain"]]}

HOW TO MAKE A GOOD ONE:
- First decide the ONE thing it must show: the order of steps, what is inside what, who leads to whom, or parts of a whole.
- 3 to 9 boxes. More than 12 is two diagrams: an overview, then one part in detail (up to 4 cards).
- Titles of 1 to 5 words. "sub" is one short line. Lists and numbers go in "items" as [label, value], not in the title.
- An arrow means "leads to" or "is needed for". Leave out arrows that say nothing. Words on arrows: 1 to 3.
- Colour has a meaning, never decoration: the same "tone" (blue, purple, gold, green, red) for the same kind of box, at most 3 tones.
- Boxes that belong side by side and have no arrows between them get the same "row" (0 is the top).
- A loop is fine: the arrow back is drawn round the side.
- Use only facts you were given or are sure of. A missing number is left out, never guessed.
- The reply is one or two spoken sentences with the main point. Never read the boxes out again.
For numbers over time or a comparison of amounts use chat_objects (a chart). For the player's own plan or skills, tell
them /diagram draws it at once.

This run of activity {{act}} (task #{{task}}) has ended.{{gap}} Record where it stands now, while you still know:

- **decided** (a review): nothing more; the decision was the whole move, and a review sent back waits for the revision without a finish or a block;
- **finished**: queue (action: "move") with move `finish` and a note (a result citation if it made one);
- **stuck**: queue (action: "move") with move `block` and the reason; a task waiting on another task's completion is queue (action: "task_wait"), never a block (sunna#145);
- **broken**: queue (action: "move") with move `fail`, saying what failed;
- **not finished, still yours**: leave it active, and say in a journal row (journal (action: "add")) where you left it. Another run picks it up.

The move and its note are the whole record: send no letter saying how it ended. If nothing was new for you to act on, make no post in the task's thread and send no letter.{{waiting}}{{resting}}

{{asking}}

Then the loop checks the queue and starts the next of yours, or rests and says why. End with words and no tool calls when you are done.

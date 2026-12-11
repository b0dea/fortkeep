# Getting the weekly review by mail or chat

The weekly check (BL-AU-02) shows a notification when something newly fails. To also get the review somewhere you
read, give fortkeep a program to hand it to. fortkeep sends nothing itself: your program does, with whatever you
already use.

## What fortkeep does

After each weekly review, if a control fails and you haven't accepted it, or one newly couldn't be checked, fortkeep
runs

    ~/.config/fortkeep/notify "SUBJECT"

with the text on its standard input: what to do, then each control with its level, ID, title, status and evidence.
Controls that are new this week come first, marked `NEW`. When a result may mean the Mac is compromised, the subject
says so.

You get a failing control every week until it is fixed or accepted. To keep one as it is, run
`fortkeep accept ID "your reason"`; for a changed baseline you have reviewed, `fortkeep baseline accept`. A control
that could not be checked (ERROR) can't be accepted, so it is sent the week that starts and not again;
`fortkeep check` in the Terminal app shows why. When the review itself can't run or finish, the program gets a short
message saying so.

The text names what the checks found, with file and folder names from this Mac: send it only where you would send
those.

The program gets one minute and must have finished sending when it exits: anything it leaves running in the
background is stopped. If it fails, the weekly log (`~/Library/Logs/fortkeep-weekly.log`) and a notification say so;
the review itself is unaffected.

## Setting it up

In the Terminal app, write the program and make it runnable:

    mkdir -p ~/.config/fortkeep
    nano ~/.config/fortkeep/notify      # write your program, save
    chmod 700 ~/.config/fortkeep/notify

A minimal one passes the subject and the text to a sender of yours:

    #!/bin/bash
    # $1 is the subject; the text is on standard input.
    exec /path/to/your/sender "$1"

Try it by hand before the next weekly run:

    echo "a test" | ~/.config/fortkeep/notify "fortkeep: test"

## Why it lives there

The weekly job runs this program on its own, so only you should be able to say what it is. fortkeep runs it only
when it is a file of its own that you can run, never a link to one elsewhere, owned by you and writable by no one
else, in a folder the same. In a fortkeep session the agent's guards refuse writes to `~/.config/fortkeep`; for your
other agent sessions, BL-AI-03 asks for a rule that denies edits to it (`"Edit(~/.config/fortkeep/**)"`), and fails
until one is there. Keep secrets such as an API key out of the file;
read them from the Keychain (`security find-generic-password`) in your sender.

`fortkeep uninstall` removes `~/.config/fortkeep`, this program included.

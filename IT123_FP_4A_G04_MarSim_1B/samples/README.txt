Sample output from each MarSim toolkit script, in the order a session would run them.
Test data only: a fresh MarSim database with no learner records.

These were captured on the group's VirtualBox VM (Ubuntu Server 24.04.5 LTS) on
27 November 2026, in the same session as the screenshots in README.pdf Section 8.
Each file shows the command as typed and its output.

01-install.txt                  marsim-install.sh on a clean server
02-service-second-copy.txt      marsim-service.sh refusing a second copy
03-service-stop.txt             marsim-service.sh stop (nginx first, then the app)
04-status-stopped.txt           marsim-status.sh while stopped (exit 1)
05-service-start.txt            marsim-service.sh start (database, app, then nginx)
06-status-running.txt           marsim-status.sh while running (exit 0)
07-pause.txt                    marsim-pause.sh pause (kill -STOP)
08-status-paused.txt            marsim-status.sh while paused (exit 3)
09-resume.txt                   marsim-pause.sh resume (kill -CONT)
10-maintenance-on.txt           marsim-maintenance.sh on, and what a browser receives
11-status-maintenance.txt       marsim-status.sh during maintenance
12-maintenance-off.txt          marsim-maintenance.sh off
13-update-good.txt              marsim-update.sh with a working update
14-update-not-a-package.txt     marsim-update.sh refusing a file that is not an update
15-update-broken.txt            marsim-update.sh detecting a deliberately broken update
16-status-after-broken-update.txt  status after the failed update (maintenance page up)
17-restore-by-hand.txt          the restore command printed by the update script
18-status-after-restore.txt     status after the restore (running again)
19-help.txt                     --help of all six scripts
20-refusals.txt                 running without sudo, and a wrong command
21-status-watch.txt             marsim-status.sh --watch (monitor mode)

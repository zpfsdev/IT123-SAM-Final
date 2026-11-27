# MarSim Service Lifecycle Toolkit

Final project for IT 123, System Administration and Maintenance, by BSIT 4A Group 4 (MarSim).
Our approved option is 1B, Service Lifecycle Control. The toolkit is six Bash scripts that install
MarSim, our capstone simulator, on Ubuntu Server 24.04 and then start, stop, monitor, update,
pause and put it into maintenance mode.

## Members

| Member | Role |
|---|---|
| Edgar Neil M. Bayoca | Group Leader / Project Manager |
| Rein Allen M. Capitulo | Systems and Security Administrator |
| Lance Christopher T. Delos Reyes | Backend Developer and Documentation Lead |
| Zsanleigh Peter F. Serra | Lead Developer (3D environment and scenario logic) |

## Files

| File | What it is |
|---|---|
| `IT123_FP_4A_G04_MarSim_1B.tar.gz` | The submission archive with the scripts, the manual page and the sample output |
| `README.pdf` | The project documentation: the application and its server, the runbook, the Required Skills Map and the specification walkthrough with screenshots from our VM |
| `IT123_FP_4A_G04_MarSim_1B/scripts/` | The six scripts (`marsim-install.sh`, `marsim-service.sh`, `marsim-status.sh`, `marsim-update.sh`, `marsim-pause.sh`, `marsim-maintenance.sh`), the shared `marsim-common.sh` and the settings template `marsim.conf.example` |
| `IT123_FP_4A_G04_MarSim_1B/man/marsim-toolkit.8` | The manual page for all six scripts. Open it with `man ./marsim-toolkit.8` from the `man` folder |
| `IT123_FP_4A_G04_MarSim_1B/samples/` | The output of every script from the run on our VM, listed in `samples/README.txt` |

The `IT123_FP_4A_G04_MarSim_1B` folder is the archive unpacked, so the scripts can be read here
without downloading it. To use them, follow Section 5 of `README.pdf`.

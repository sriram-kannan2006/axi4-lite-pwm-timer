#!/bin/bash
# Cadence Xcelium simulation (run from inside the cadence/ folder)
#   batch  : ./run_xrun.sh
#   GUI    : ./run_xrun.sh gui     (opens SimVision with waveforms)
if [ "$1" == "gui" ]; then
    xrun -64bit -sv -access +rwc -f filelist.f -top tb_axi_pwm_timer -gui
else
    xrun -64bit -sv -access +rwc -f filelist.f -top tb_axi_pwm_timer
fi
# Older Cadence versions (Incisive) use 'irun' instead of 'xrun' with the same options.

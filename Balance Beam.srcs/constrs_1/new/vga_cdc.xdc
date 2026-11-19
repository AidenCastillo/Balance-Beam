set_false_path -to [get_pins -regexp {^(request_sync_reg|ack_sync_reg)\[0\]/D$}]

set_max_delay -datapath_only 20.0 \
    -from [get_cells -regexp {^sample_data_reg\[[0-9]+\]$}] \
    -to [get_cells -regexp {^pixel_sample_reg\[[0-9]+\]$}]

# Запускать в открытом synthesized/implemented design.
foreach pblock [get_pblocks -quiet pb_kuz_seq_*] {
    delete_pblocks $pblock
}

set width 28
set height 25
set step_x 13
set step_y 20
set x_start 0

for {set core 0} {$core < 2} {incr core} {
    if {$core == 0} {
        set name enc
        set module encrypter
        set y_start 20
    } else {
        set name dec
        set module decrypter
        set y_start 100
    }

    for {set i 0} {$i < 9} {incr i} {
        # Три блока по вертикали, три вправо, три по обратной вертикали.
        if {$i < 3} {
            set column 0
            set row $i
        } elseif {$i < 6} {
            set column [expr {$i - 2}]
            set row 2
        } else {
            set column 4
            set row [expr {8 - $i}]
        }

        # ENC — перевёрнутая П, DEC — П.
        if {$core == 0} {
            set row [expr {2 - $row}]
        }

        set x_min [expr {$x_start + $column * $step_x}]
        set y_min [expr {$y_start + $row * $step_y}]
        set x_max [expr {$x_min + $width - 1}]
        set y_max [expr {$y_min + $height - 1}]

        set pblock pb_kuz_seq_${name}_r${i}
        set cell [format {^ACCELERATOR/KUZ/%s/pipeline/rounds\[%d\]\.transform$} $module $i]

        create_pblock $pblock
        resize_pblock $pblock -add SLICE_X${x_min}Y${y_min}:SLICE_X${x_max}Y${y_max}
        add_cells_to_pblock $pblock [get_cells -hierarchical -regexp $cell]
        set_property IS_SOFT TRUE [get_pblocks $pblock]
    }
}

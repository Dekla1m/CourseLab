
create_pblock pb_kuz_seq_enc_r0
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r0] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[0].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r0] -add {SLICE_X0Y77:SLICE_X39Y107}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r0]
create_pblock pb_kuz_seq_enc_r1
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r1] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[1].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r1] -add {SLICE_X0Y57:SLICE_X39Y87}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r1]
create_pblock pb_kuz_seq_enc_r2
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r2] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[2].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r2] -add {SLICE_X0Y40:SLICE_X39Y64}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r2]
create_pblock pb_kuz_seq_enc_r3
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r3] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[3].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r3] -add {SLICE_X0Y20:SLICE_X39Y44}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r3]
create_pblock pb_kuz_seq_enc_r4
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r4] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[4].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r4] -add {SLICE_X32Y20:SLICE_X59Y44}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r4]
create_pblock pb_kuz_seq_enc_r5
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r5] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[5].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r5] -add {SLICE_X54Y20:SLICE_X81Y44}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r5]
create_pblock pb_kuz_seq_enc_r6
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r6] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[6].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r6] -add {SLICE_X54Y40:SLICE_X81Y64}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r6]
create_pblock pb_kuz_seq_enc_r7
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r7] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[7].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r7] -add {SLICE_X54Y60:SLICE_X81Y84}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r7]
create_pblock pb_kuz_seq_enc_r8
add_cells_to_pblock [get_pblocks pb_kuz_seq_enc_r8] [get_cells -quiet [list {ACCELERATOR/KUZ/encrypter/pipeline/rounds[8].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_enc_r8] -add {SLICE_X54Y77:SLICE_X81Y107}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_enc_r8]
create_pblock pb_kuz_seq_dec_r0
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r0] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[0].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r0] -add {SLICE_X0Y100:SLICE_X39Y124}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r0]
create_pblock pb_kuz_seq_dec_r1
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r1] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[1].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r1] -add {SLICE_X0Y120:SLICE_X39Y144}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r1]
create_pblock pb_kuz_seq_dec_r2
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r2] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[2].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r2] -add {SLICE_X0Y140:SLICE_X39Y164}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r2]
create_pblock pb_kuz_seq_dec_r3
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r3] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[3].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r3] -add {SLICE_X0Y160:SLICE_X39Y184}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r3]
create_pblock pb_kuz_seq_dec_r4
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r4] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[4].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r4] -add {SLICE_X32Y160:SLICE_X59Y184}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r4]
create_pblock pb_kuz_seq_dec_r5
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r5] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[5].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r5] -add {SLICE_X54Y160:SLICE_X81Y184}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r5]
create_pblock pb_kuz_seq_dec_r6
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r6] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[6].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r6] -add {SLICE_X54Y137:SLICE_X81Y167}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r6]
create_pblock pb_kuz_seq_dec_r7
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r7] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[7].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r7] -add {SLICE_X54Y120:SLICE_X81Y144}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r7]
create_pblock pb_kuz_seq_dec_r8
add_cells_to_pblock [get_pblocks pb_kuz_seq_dec_r8] [get_cells -quiet [list {ACCELERATOR/KUZ/decrypter/pipeline/rounds[8].transform}]]
resize_pblock [get_pblocks pb_kuz_seq_dec_r8] -add {SLICE_X54Y100:SLICE_X81Y124}
set_property IS_SOFT TRUE [get_pblocks pb_kuz_seq_dec_r8]

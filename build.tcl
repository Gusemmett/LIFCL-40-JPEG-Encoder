prj_create -name "spi_test" -dir "/home/ubuntu/fpga_project" -dev "LIFCL-40-9BG400C" -impl "impl_1" -synthesis "synplify"
prj_add_source /home/ubuntu/fpga_project/rtl/spi_slave.v
prj_add_source /home/ubuntu/fpga_project/rtl/protocol_handler.v
prj_add_source /home/ubuntu/fpga_project/rtl/row_buffer.v
prj_add_source /home/ubuntu/fpga_project/rtl/color_convert.v
prj_add_source /home/ubuntu/fpga_project/rtl/dct_channel.v
prj_add_source /home/ubuntu/fpga_project/rtl/dct_2d.v
prj_add_source /home/ubuntu/fpga_project/rtl/quantizer.v
prj_add_source /home/ubuntu/fpga_project/rtl/zigzag.v
prj_add_source /home/ubuntu/fpga_project/rtl/dc_delta.v
prj_add_source /home/ubuntu/fpga_project/rtl/huffman_encoder.v
prj_add_source /home/ubuntu/fpga_project/rtl/output_fifo.v
prj_add_source /home/ubuntu/fpga_project/rtl/top.v
prj_add_source /home/ubuntu/fpga_project/constraints/spi_test.pdc
prj_run Synthesis -impl impl_1
prj_run Map -impl impl_1
prj_run PAR -impl impl_1
prj_run Export -impl impl_1 -task Bitgen
prj_save
prj_close

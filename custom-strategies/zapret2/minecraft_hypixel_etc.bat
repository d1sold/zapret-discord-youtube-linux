start "zapret: %~n0" /min "%BIN%winws2.exe" --wf-tcp-out=25565 --wf-udp-out=25565 ^
--lua-init=@"%LUA%blobs.lua" --lua-init=@"%LUA%zapret-lib.lua" --lua-init=@"%LUA%zapret-antidpi.lua" ^
--name="Minecraft" --filter-tcp=25565 --ipset-exclude="%LISTS%ipset-exclude.txt" ^
--out-range=-n5 --payload=all --lua-desync=multisplit:pos=1:seqovl=582:seqovl_pattern=tls_4pda

start "zapret: %~n0" /min "%BIN%winws2.exe" --wf-tcp-out=80,443,2053,2083,2087,2096,8443,%GameFilterTCP% --wf-udp-out=443,19294-19344,50000-50100,%GameFilterUDP% %YoutubeWSOptions% ^

--lua-init=@"%LUA%blobs.lua" --lua-init=@"%LUA%zapret-lib.lua" --lua-init=@"%LUA%zapret-antidpi.lua" ^

--template=i --ipset-exclude="%LISTS%ipset-exclude.txt" --ipset-exclude="%LISTS%ipset-exclude-user.txt" --new ^
--template=h --import=i --hostlist-exclude="%LISTS%list-exclude.txt" --hostlist-exclude="%LISTS%list-exclude-user.txt" --new ^

%YoutubeWSProfile% ^
--name="Domain QUIC" --filter-udp=443 --import=h --hostlist="%LISTS%list-general.txt" --hostlist="%LISTS%list-general-user.txt" ^
--payload=quic_initial --lua-desync=fake:blob=quic_google:repeats=6 --new ^
--name="Discord Voice" --filter-udp=19294-19344,50000-50100 --filter-l7=discord,stun ^
--payload=discord_ip_discovery,stun --lua-desync=fake:blob=quic_google:repeats=6 --new ^
--name="Discord Media" --filter-tcp=2053,2083,2087,2096,8443 --hostlist-domains=discord.media ^
--payload=tls_client_hello --lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6 --new ^
--name="YouTube" --filter-tcp=443 --hostlist="%LISTS%list-google.txt" ^
--payload=tls_client_hello --lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6 --new ^
--name="Domain HTTP and TLS" --filter-tcp=80,443 --import=h --hostlist="%LISTS%list-general.txt" --hostlist="%LISTS%list-general-user.txt" ^
--payload=http_req,tls_client_hello --lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6 --new ^
--name="IP QUIC" --filter-udp=443 --import=h --ipset="%LISTS%ipset-all.txt" ^
--payload=quic_initial --lua-desync=fake:blob=quic_google:repeats=6 --new ^
--name="IP HTTP and TLS" --filter-tcp=80,443,%GameFilterTCP% --import=i --ipset="%LISTS%ipset-all.txt" ^
--payload=http_req,tls_client_hello --lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6 --new ^
--name="GameFilter UDP" --filter-udp=%GameFilterUDP% --import=i --ipset="%LISTS%ipset-all.txt" ^
--out-range=-n3 --payload=all --lua-desync=fake:blob=quic_google:repeats=12:ip_autottl=2,3-20

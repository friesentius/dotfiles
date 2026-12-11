#!/usr/bin/env bash
set -euo pipefail
read_cpu(){ awk '/^cpu /{t=0; for(i=2;i<=9;i++)t+=$i; print t,$5+$6; exit}' /proc/stat; }
read -r t1 i1 < <(read_cpu); sleep 0.15; read -r t2 i2 < <(read_cpu)
cpu=0; ((t2>t1)) && cpu=$((100*((t2-t1)-(i2-i1))/(t2-t1)))
ram=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if(t)printf "%.0f",100*(t-a)/t}' /proc/meminfo)
disk=$(df -P / | awk 'NR==2{print $5}')
printf 'CPU %s%% | RAM %s%% | / %s\n' "$cpu" "$ram" "$disk"

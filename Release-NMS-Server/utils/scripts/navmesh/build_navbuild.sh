#!/bin/bash
# Builds the voidforged-navbuild image on the box from the server source (~/voidforged/src). Run on the box host:
#   bash ~/voidforged/src/utils/scripts/navmesh/build_navbuild.sh
# Then build a zone's navmesh (writes to ~/voidforged/navwork/<zone>.nav; the live maps are not touched):
#   docker run --rm -v ~/voidforged/runtime/maps:/maps:ro -v ~/voidforged/navwork:/out voidforged-navbuild \
#       /maps/base/<zone>.map /out/<zone>.nav [key=value ...]
set -e
SRC=~/voidforged/src
CTX=$(mktemp -d)
trap 'rm -rf "$CTX"' EXIT
cp -r $SRC/submodules/recastnavigation/Recast $SRC/submodules/recastnavigation/Detour $CTX/
cp -r $SRC/submodules/glm/glm $CTX/glm_inc
mkdir -p $CTX/glm && mv $CTX/glm_inc $CTX/glm/glm
cp $SRC/utils/scripts/navmesh/navbuild.cpp $SRC/utils/scripts/navmesh/Dockerfile $CTX/
python3 $SRC/utils/scripts/navmesh/extract_loader.py $SRC/zone/map.cpp $CTX/map_loader.inc
docker build -t voidforged-navbuild $CTX
mkdir -p ~/voidforged/navwork

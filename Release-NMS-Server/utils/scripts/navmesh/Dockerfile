# navbuild: the EQEmu navmesh builder (navbuild.cpp). Same base and packages as the server image's build stage,
# so Docker reuses that cached layer. Build context: a folder made by build_navbuild.sh (Recast, Detour, glm,
# navbuild.cpp and the map_loader.inc that extract_loader.py makes from zone/map.cpp).
#   docker run --rm -v <maps dir>:/maps voidforged-navbuild /maps/base/<zone>.map /maps/out/<zone>.nav [key=value ...]
FROM debian:bookworm AS build
RUN apt-get update && apt-get install -y --no-install-recommends build-essential cmake git ninja-build \
    pkg-config libtool make libsodium-dev libmariadb-dev libssl-dev zlib1g-dev uuid-dev libcurl4-openssl-dev \
    libyaml-cpp-dev libperl-dev perl liblua5.1-dev libluabind-dev libboost-dev
COPY Recast /rn/Recast
COPY Detour /rn/Detour
COPY glm /glm
COPY navbuild.cpp map_loader.inc /work/
WORKDIR /work
RUN g++ -O2 -std=c++17 -I. -I/glm -I/rn/Recast/Include -I/rn/Detour/Include navbuild.cpp \
       /rn/Recast/Source/*.cpp /rn/Detour/Source/*.cpp -lz -o /usr/local/bin/navbuild
ENTRYPOINT ["navbuild"]

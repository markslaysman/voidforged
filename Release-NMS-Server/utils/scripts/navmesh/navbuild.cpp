// navbuild: builds an EQEmu navigation mesh (.nav, "EQNAVMESH" version 2) from a zone's .map file, with the
// server's own Recast/Detour (submodules/recastnavigation), so the result loads exactly as the zone loads it.
// The .map geometry comes from zone/map.cpp Map::LoadV2, copied in at build time by extract_loader.py.
//
//   navbuild <in.map> <out.nav> [key=value ...]
//
// Settings (map_edit's defaults, the ones the stock .nav files were built with):
//   cs=0.8 ch=0.4 height=6.55 radius=1.31 climb=6.55 slope=60 region_min=8 region_merge=20 edge_len=12
//   edge_err=1.3 verts=6 detail_dist=6 detail_err=1 tile=512
// Every polygon is area 0 (normal ground) with flag 1 (PathingNormal). The zone keeps no water volumes in the
// navmesh: zone/pathfinder_nav_mesh.cpp only filters on these.

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <tuple>
#include <vector>

#include <glm/vec3.hpp>
#include <zlib.h>

#include "Recast.h"
#include "DetourCommon.h"
#include "DetourNavMesh.h"
#include "DetourNavMeshBuilder.h"

typedef uint8_t  uint8;
typedef uint32_t uint32;

namespace EQ {
	static uint32 InflateData(const char *in, uint32 in_len, char *out, uint32 out_len)
	{
		uLongf dest = out_len;
		if (uncompress((Bytef *)out, &dest, (const Bytef *)in, in_len) != Z_OK) {
			return 0;
		}
		return (uint32)dest;
	}
}

static void RotateVertex(glm::vec3 &v, float rx, float ry, float rz)
{
	glm::vec3 nv = v;
	nv.y = (std::cos(rx) * v.y) - (std::sin(rx) * v.z);
	nv.z = (std::sin(rx) * v.y) + (std::cos(rx) * v.z);
	v = nv;
	nv.x = (std::cos(ry) * v.x) + (std::sin(ry) * v.z);
	nv.z = -(std::sin(ry) * v.x) + (std::cos(ry) * v.z);
	v = nv;
	nv.x = (std::cos(rz) * v.x) - (std::sin(rz) * v.y);
	nv.y = (std::sin(rz) * v.x) + (std::cos(rz) * v.y);
	v = nv;
}

static void ScaleVertex(glm::vec3 &v, float sx, float sy, float sz)
{
	v.x *= sx; v.y *= sy; v.z *= sz;
}

static void TranslateVertex(glm::vec3 &v, float tx, float ty, float tz)
{
	v.x += tx; v.y += ty; v.z += tz;
}

struct ModelEntry {
	struct Poly {
		uint32 v1, v2, v3;
		uint8  vis;
	};
	std::vector<glm::vec3> verts;
	std::vector<Poly>      polys;
};

// Generated from zone/map.cpp: static bool LoadMapV2(FILE *f, std::vector<glm::vec3> &verts, std::vector<uint32> &indices)
#include "map_loader.inc"

struct Settings {
	float cs = 0.8f, ch = 0.4f, height = 6.55f, radius = 1.31f, climb = 6.55f, slope = 60.0f;
	float region_min = 8, region_merge = 20, edge_len = 12, edge_err = 1.3f, verts = 6;
	float detail_dist = 6, detail_err = 1, tile = 512;
};

static bool SetSetting(Settings &s, const std::string &kv)
{
	const auto eq = kv.find('=');
	if (eq == std::string::npos) {
		return false;
	}
	const std::string k = kv.substr(0, eq);
	const float v = std::strtof(kv.c_str() + eq + 1, nullptr);
	std::map<std::string, float *> m = {
		{"cs", &s.cs}, {"ch", &s.ch}, {"height", &s.height}, {"radius", &s.radius}, {"climb", &s.climb},
		{"slope", &s.slope}, {"region_min", &s.region_min}, {"region_merge", &s.region_merge},
		{"edge_len", &s.edge_len}, {"edge_err", &s.edge_err}, {"verts", &s.verts},
		{"detail_dist", &s.detail_dist}, {"detail_err", &s.detail_err}, {"tile", &s.tile},
	};
	auto it = m.find(k);
	if (it == m.end()) {
		return false;
	}
	*it->second = v;
	return true;
}

int main(int argc, char **argv)
{
	if (argc < 3) {
		std::fprintf(stderr, "usage: navbuild <in.map> <out.nav> [key=value ...]\n");
		return 2;
	}
	Settings s;
	for (int i = 3; i < argc; ++i) {
		if (!SetSetting(s, argv[i])) {
			std::fprintf(stderr, "unknown setting %s\n", argv[i]);
			return 2;
		}
	}

	FILE *f = std::fopen(argv[1], "rb");
	if (!f) {
		std::fprintf(stderr, "can't open %s\n", argv[1]);
		return 1;
	}
	uint32 version = 0;
	if (std::fread(&version, sizeof(version), 1, f) != 1 || version != 0x02000000) {
		std::fprintf(stderr, "not a V2 map\n");
		return 1;
	}
	std::vector<glm::vec3> mverts;
	std::vector<uint32>    mindices;
	if (!LoadMapV2(f, mverts, mindices)) {
		std::fprintf(stderr, "map load failed\n");
		return 1;
	}
	std::fclose(f);

	// EQ (x, y, z), z up -> Recast (x, z, y), y up; the same mapping as zone/pathfinder_nav_mesh.cpp
	std::vector<float> verts;
	verts.reserve(mverts.size() * 3);
	for (auto &v : mverts) {
		verts.push_back(v.x);
		verts.push_back(v.z);
		verts.push_back(v.y);
	}
	std::vector<int> tris(mindices.begin(), mindices.end());
	const int ntris = (int)tris.size() / 3;

	// Swapping two axes mirrors the geometry, which flips triangle winding. Floors must face up for Recast:
	// count the near-flat triangles each way and flip every triangle if most face down.
	int up = 0, down = 0;
	for (int i = 0; i < ntris; ++i) {
		float n[3];
		const float *a = &verts[tris[i * 3] * 3], *b = &verts[tris[i * 3 + 1] * 3], *c = &verts[tris[i * 3 + 2] * 3];
		float e0[3] = { b[0] - a[0], b[1] - a[1], b[2] - a[2] }, e1[3] = { c[0] - a[0], c[1] - a[1], c[2] - a[2] };
		rcVcross(n, e0, e1);
		const float len = std::sqrt(rcVdot(n, n));
		if (len <= 0) {
			continue;
		}
		if (n[1] / len > 0.7f) { ++up; } else if (n[1] / len < -0.7f) { ++down; }
	}
	if (down > up) {
		for (int i = 0; i < ntris; ++i) {
			std::swap(tris[i * 3 + 1], tris[i * 3 + 2]);
		}
	}
	std::printf("map: %zu verts, %d tris (flat up %d, down %d%s)\n", mverts.size(), ntris, up, down,
		down > up ? ", flipped" : "");

	float bmin[3], bmax[3];
	rcCalcBounds(verts.data(), (int)verts.size() / 3, bmin, bmax);

	// Triangle bounds, to pick each tile's triangles quickly
	std::vector<float> tb(ntris * 4);
	for (int i = 0; i < ntris; ++i) {
		float mnx = 1e30f, mnz = 1e30f, mxx = -1e30f, mxz = -1e30f;
		for (int k = 0; k < 3; ++k) {
			const float *v = &verts[tris[i * 3 + k] * 3];
			mnx = std::min(mnx, v[0]); mxx = std::max(mxx, v[0]);
			mnz = std::min(mnz, v[2]); mxz = std::max(mxz, v[2]);
		}
		tb[i * 4] = mnx; tb[i * 4 + 1] = mnz; tb[i * 4 + 2] = mxx; tb[i * 4 + 3] = mxz;
	}

	rcConfig cfg{};
	cfg.cs = s.cs;
	cfg.ch = s.ch;
	cfg.walkableSlopeAngle = s.slope;
	cfg.walkableHeight = (int)std::ceil(s.height / cfg.ch);
	cfg.walkableClimb = (int)std::floor(s.climb / cfg.ch);
	cfg.walkableRadius = (int)std::ceil(s.radius / cfg.cs);
	cfg.maxEdgeLen = (int)(s.edge_len / s.cs);
	cfg.maxSimplificationError = s.edge_err;
	cfg.minRegionArea = (int)rcSqr(s.region_min);
	cfg.mergeRegionArea = (int)rcSqr(s.region_merge);
	cfg.maxVertsPerPoly = (int)s.verts;
	cfg.tileSize = (int)s.tile;
	cfg.borderSize = cfg.walkableRadius + 3;
	cfg.width = cfg.tileSize + cfg.borderSize * 2;
	cfg.height = cfg.tileSize + cfg.borderSize * 2;
	cfg.detailSampleDist = s.detail_dist < 0.9f ? 0 : s.cs * s.detail_dist;
	cfg.detailSampleMaxError = s.ch * s.detail_err;

	const float tile_world = cfg.tileSize * cfg.cs;
	const int tw = (int)std::ceil((bmax[0] - bmin[0]) / tile_world);
	const int th = (int)std::ceil((bmax[2] - bmin[2]) / tile_world);

	dtNavMeshParams params{};
	rcVcopy(params.orig, bmin);
	params.tileWidth = tile_world;
	params.tileHeight = tile_world;
	int tile_bits = std::min((int)dtIlog2(dtNextPow2(tw * th)), 14);
	int poly_bits = 22 - tile_bits;
	params.maxTiles = 1 << tile_bits;
	params.maxPolys = 1 << poly_bits;

	dtNavMesh *nav = dtAllocNavMesh();
	if (dtStatusFailed(nav->init(&params))) {
		std::fprintf(stderr, "navmesh init failed\n");
		return 1;
	}

	rcContext ctx(false);
	struct OutTile { uint32 ref; std::vector<unsigned char> data; };
	std::vector<OutTile> out;
	int total_polys = 0;

	for (int ty = 0; ty < th; ++ty) {
		for (int tx = 0; tx < tw; ++tx) {
			rcConfig tc = cfg;
			tc.bmin[0] = bmin[0] + tx * tile_world;
			tc.bmin[1] = bmin[1];
			tc.bmin[2] = bmin[2] + ty * tile_world;
			tc.bmax[0] = bmin[0] + (tx + 1) * tile_world;
			tc.bmax[1] = bmax[1];
			tc.bmax[2] = bmin[2] + (ty + 1) * tile_world;
			tc.bmin[0] -= tc.borderSize * tc.cs;
			tc.bmin[2] -= tc.borderSize * tc.cs;
			tc.bmax[0] += tc.borderSize * tc.cs;
			tc.bmax[2] += tc.borderSize * tc.cs;

			std::vector<int> ttris;
			for (int i = 0; i < ntris; ++i) {
				if (tb[i * 4] > tc.bmax[0] || tb[i * 4 + 2] < tc.bmin[0] || tb[i * 4 + 1] > tc.bmax[2] || tb[i * 4 + 3] < tc.bmin[2]) {
					continue;
				}
				ttris.push_back(tris[i * 3]);
				ttris.push_back(tris[i * 3 + 1]);
				ttris.push_back(tris[i * 3 + 2]);
			}
			const int nt = (int)ttris.size() / 3;
			if (!nt) {
				continue;
			}

			rcHeightfield *solid = rcAllocHeightfield();
			rcCreateHeightfield(&ctx, *solid, tc.width, tc.height, tc.bmin, tc.bmax, tc.cs, tc.ch);
			std::vector<unsigned char> areas(nt, 0);
			rcMarkWalkableTriangles(&ctx, tc.walkableSlopeAngle, verts.data(), (int)verts.size() / 3, ttris.data(), nt, areas.data());
			rcRasterizeTriangles(&ctx, verts.data(), (int)verts.size() / 3, ttris.data(), areas.data(), nt, *solid, tc.walkableClimb);
			rcFilterLowHangingWalkableObstacles(&ctx, tc.walkableClimb, *solid);
			rcFilterLedgeSpans(&ctx, tc.walkableHeight, tc.walkableClimb, *solid);
			rcFilterWalkableLowHeightSpans(&ctx, tc.walkableHeight, *solid);

			rcCompactHeightfield *chf = rcAllocCompactHeightfield();
			rcBuildCompactHeightfield(&ctx, tc.walkableHeight, tc.walkableClimb, *solid, *chf);
			rcFreeHeightField(solid);
			rcErodeWalkableArea(&ctx, tc.walkableRadius, *chf);
			rcBuildDistanceField(&ctx, *chf);
			rcBuildRegions(&ctx, *chf, tc.borderSize, tc.minRegionArea, tc.mergeRegionArea);

			rcContourSet *cset = rcAllocContourSet();
			rcBuildContours(&ctx, *chf, tc.maxSimplificationError, tc.maxEdgeLen, *cset);
			if (!cset->nconts) {
				rcFreeContourSet(cset);
				rcFreeCompactHeightfield(chf);
				continue;
			}
			rcPolyMesh *pmesh = rcAllocPolyMesh();
			rcBuildPolyMesh(&ctx, *cset, tc.maxVertsPerPoly, *pmesh);
			rcPolyMeshDetail *dmesh = rcAllocPolyMeshDetail();
			rcBuildPolyMeshDetail(&ctx, *pmesh, *chf, tc.detailSampleDist, tc.detailSampleMaxError, *dmesh);
			rcFreeCompactHeightfield(chf);
			rcFreeContourSet(cset);

			if (pmesh->npolys > 0 && pmesh->nverts < 0xffff) {
				for (int i = 0; i < pmesh->npolys; ++i) {
					pmesh->areas[i] = 0;   // normal ground
					pmesh->flags[i] = 1;   // PathingNormal
				}
				dtNavMeshCreateParams p{};
				p.verts = pmesh->verts;
				p.vertCount = pmesh->nverts;
				p.polys = pmesh->polys;
				p.polyAreas = pmesh->areas;
				p.polyFlags = pmesh->flags;
				p.polyCount = pmesh->npolys;
				p.nvp = pmesh->nvp;
				p.detailMeshes = dmesh->meshes;
				p.detailVerts = dmesh->verts;
				p.detailVertsCount = dmesh->nverts;
				p.detailTris = dmesh->tris;
				p.detailTriCount = dmesh->ntris;
				p.walkableHeight = s.height;
				p.walkableRadius = s.radius;
				p.walkableClimb = s.climb;
				p.tileX = tx;
				p.tileY = ty;
				p.tileLayer = 0;
				rcVcopy(p.bmin, pmesh->bmin);
				rcVcopy(p.bmax, pmesh->bmax);
				p.cs = tc.cs;
				p.ch = tc.ch;
				p.buildBvTree = true;

				unsigned char *data = nullptr;
				int size = 0;
				if (dtCreateNavMeshData(&p, &data, &size)) {
					dtTileRef ref = 0;
					if (dtStatusSucceed(nav->addTile(data, size, 0, 0, &ref))) {
						out.push_back({ (uint32)ref, std::vector<unsigned char>(data, data + size) });
						total_polys += pmesh->npolys;
					} else {
						dtFree(data);
					}
				}
			}
			rcFreePolyMesh(pmesh);
			rcFreePolyMeshDetail(dmesh);
		}
	}
	std::printf("tiles %zu of %dx%d, polys %d\n", out.size(), tw, th, total_polys);

	// EQNAVMESH v2: magic, version, compressed size, raw size, zlib(tile count, params, (ref, size, data)...)
	std::vector<unsigned char> raw;
	auto put = [&raw](const void *p, size_t n) { raw.insert(raw.end(), (const unsigned char *)p, (const unsigned char *)p + n); };
	uint32 count = (uint32)out.size();
	put(&count, 4);
	put(&params, sizeof(params));
	for (auto &t : out) {
		int32_t size = (int32_t)t.data.size();
		put(&t.ref, 4);
		put(&size, 4);
		put(t.data.data(), t.data.size());
	}
	uLongf clen = compressBound(raw.size());
	std::vector<unsigned char> comp(clen);
	if (compress2(comp.data(), &clen, raw.data(), raw.size(), 9) != Z_OK) {
		std::fprintf(stderr, "compress failed\n");
		return 1;
	}
	FILE *o = std::fopen(argv[2], "wb");
	if (!o) {
		std::fprintf(stderr, "can't write %s\n", argv[2]);
		return 1;
	}
	uint32 nav_version = 2, data_size = (uint32)clen, buffer_size = (uint32)raw.size();
	std::fwrite("EQNAVMESH", 9, 1, o);
	std::fwrite(&nav_version, 4, 1, o);
	std::fwrite(&data_size, 4, 1, o);
	std::fwrite(&buffer_size, 4, 1, o);
	std::fwrite(comp.data(), clen, 1, o);
	std::fclose(o);
	std::printf("wrote %s (%u bytes)\n", argv[2], data_size + 21);
	dtFreeNavMesh(nav);
	return 0;
}

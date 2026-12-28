/* Table-driven colour schemes: perceptually uniform maps (viridis, inferno,
 * magma, from matplotlib, CC0) and the Fire and Ice lookup tables that
 * ImageJ users know. Each is a short list of control points interpolated
 * into a 256-entry table at construction. Added for the macOS port. */
#include "viewer/colour_schemes/base.h"
#include "viewer/ColourScheme.h"
#include "viewer/ColourSchemeFactory.h"
#include "simparm/Object.h"
#include <vector>

namespace dStorm {
namespace viewer {
namespace colour_schemes {

namespace {

struct RGB { unsigned char r, g, b; };

class Table : public ColourScheme {
    std::vector<Pixel> table;
    virtual Table* clone_() const { return new Table(*this); }
  public:
    Table(bool invert, const RGB* points, int count)
        : ColourScheme(invert), table(256)
    {
        for (int i = 0; i < 256; ++i) {
            double pos = i * (count - 1) / 255.0;
            int lo = int(pos); if (lo >= count - 1) lo = count - 2;
            double t = pos - lo;
            const RGB& a = points[lo]; const RGB& b = points[lo + 1];
            table[i] = Pixel( (unsigned char) round(a.r + (b.r - a.r) * t),
                              (unsigned char) round(a.g + (b.g - a.g) * t),
                              (unsigned char) round(a.b + (b.b - a.b) * t) );
        }
    }
    Pixel getPixel( Im::Position, BrightnessType br ) const
        { return inv( table[ br & 0xFF ] ); }
    Pixel getKeyPixel( BrightnessType br ) const
        { return getPixel(Im::Position::Zero(), br ); }
};

struct TableConfig : public ColourSchemeFactory {
    const RGB* points; int count;
    TableConfig(std::string name, std::string desc, const RGB* points, int count)
        : ColourSchemeFactory(name, desc), points(points), count(count) {}
    TableConfig* clone() const { return new TableConfig(*this); }
    std::auto_ptr<ColourScheme> make_backend( bool invert ) const
        { return std::auto_ptr<ColourScheme>(new Table(invert, points, count)); }
    void attach_ui( simparm::NodeHandle at ) { attach_parent(at); }
    void add_listener( simparm::BaseAttribute::Listener ) {}
};

const RGB viridis[] = {
    {68,1,84}, {72,36,117}, {65,68,135}, {53,95,141}, {42,120,142}, {33,144,141},
    {34,168,132}, {68,191,112}, {122,209,81}, {189,223,38}, {253,231,37} };
const RGB inferno[] = {
    {0,0,4}, {22,11,57}, {66,10,104}, {106,23,110}, {147,38,103}, {188,55,84},
    {221,81,58}, {243,120,25}, {252,165,10}, {246,215,70}, {252,255,164} };
const RGB magma[] = {
    {0,0,4}, {20,14,54}, {59,15,112}, {100,26,128}, {140,41,129}, {183,55,121},
    {222,73,104}, {247,112,92}, {254,159,109}, {254,207,146}, {252,253,191} };
const RGB fire[] = {
    {0,0,0}, {0,0,61}, {1,0,96}, {25,0,130}, {49,0,165}, {73,0,192}, {98,0,220}, {122,0,227},
    {146,0,210}, {162,0,181}, {173,0,151}, {184,0,122}, {195,0,93}, {207,14,64}, {217,35,35}, {229,57,5},
    {240,79,0}, {252,101,0}, {255,117,0}, {255,133,0}, {255,147,0}, {255,161,0}, {255,175,0}, {255,190,0},
    {255,205,0}, {255,219,0}, {255,234,0}, {255,248,35}, {255,255,98}, {255,255,160}, {255,255,223}, {255,255,255} };
const RGB ice[] = {
    {0,156,140}, {0,165,147}, {0,176,158}, {0,184,166}, {0,190,170}, {0,196,176}, {19,193,209}, {29,184,220},
    {50,171,234}, {48,162,225}, {79,146,236}, {112,125,246}, {134,107,250}, {158,93,251}, {186,81,250}, {201,87,250},
    {217,92,245}, {229,97,230}, {242,95,230}, {250,93,222}, {250,93,202}, {250,90,180}, {250,85,163}, {251,69,142},
    {250,64,123}, {250,54,114}, {250,47,106}, {250,35,94}, {251,19,84}, {251,0,64}, {243,4,26}, {230,0,27} };

template <int N> int len(const RGB (&)[N]) { return N; }

}

std::auto_ptr<ColourSchemeFactory> make_viridis_factory()
    { return std::auto_ptr<ColourSchemeFactory>(new TableConfig("Viridis", "Viridis (purple to yellow, uniform)", viridis, len(viridis))); }
std::auto_ptr<ColourSchemeFactory> make_inferno_factory()
    { return std::auto_ptr<ColourSchemeFactory>(new TableConfig("Inferno", "Inferno (black to yellow, uniform)", inferno, len(inferno))); }
std::auto_ptr<ColourSchemeFactory> make_magma_factory()
    { return std::auto_ptr<ColourSchemeFactory>(new TableConfig("Magma", "Magma (black to cream, uniform)", magma, len(magma))); }
std::auto_ptr<ColourSchemeFactory> make_fire_factory()
    { return std::auto_ptr<ColourSchemeFactory>(new TableConfig("Fire", "Fire (ImageJ lookup table)", fire, len(fire))); }
std::auto_ptr<ColourSchemeFactory> make_ice_factory()
    { return std::auto_ptr<ColourSchemeFactory>(new TableConfig("Ice", "Ice (ImageJ lookup table)", ice, len(ice))); }

}
}
}

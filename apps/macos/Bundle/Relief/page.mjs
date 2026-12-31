// The page of the map with relief (ADR 033). It draws, and moves the way Folium says. Folium has the photos, the pins and
// everything that can be clicked, and this page knows of none of them. All its addresses lead to Folium.
import * as maplibre from './maplibre-gl.mjs';

const MARK = 'folium-camera', GROUND = 'folium-ground';
const TILTS = [0, 70], ZOOMS = [0, 16];
// A net of heights has a point about every so many points of the screen. Folium takes up to 100 on each side.
const MESH = 24, SIDES = [41, 99];

const tell = report => window.webkit?.messageHandlers.folium.postMessage(JSON.stringify(report));
const within = (value, [least, most]) => Math.min(Math.max(value, least), most);
const round = (value, digits) => Number(value.toFixed(digits));

// Where the buttons lead while the map is on its way, and where to go once there is a map.
let goal = {}, later;
let map, style, matrix, hasGround = false, isDrawn = false, lastNet = 0, netTimer = 0;

/** Where the world is, from its upper left corner, in shares of it. */
const share = ({ lng, lat }) => {
    const s = Math.sin(lat * Math.PI / 180);
    return [(lng + 180) / 360, 0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)];
};
const spot = (x, y) => [x * 360 - 180, Math.atan(Math.sinh(Math.PI * (1 - 2 * y))) * 180 / Math.PI];

function tellCamera() {
    if (!matrix || matrix.some(value => !Number.isFinite(value))) return;
    const { lng, lat } = map.getCenter();
    tell({ kind: 'camera', longitude: lng, latitude: lat, zoom: map.getZoom() + 1, turn: map.getBearing(), tilt: map.getPitch(),
           isMoving: map.isMoving(), width: map.getContainer().clientWidth, height: map.getContainer().clientHeight, matrix });
}

/** Heights at a net of points over a part of the world. */
function net([left, top, right, bottom], side = SIDES[0]) {
    const heights = [];
    for (let row = 0; row < side; row++) for (let column = 0; column < side; column++) {
        const at = spot(left + (right - left) * column / (side - 1), top + (bottom - top) * row / (side - 1));
        heights.push(round(map.queryTerrainElevation(at) ?? 0, 1));
    }
    return { left, top, right, bottom, side, heights };
}

/** A fine net around the middle and a coarse one over everything that shows. Before all of the ground is there, the
    engine says 0 where it knows nothing, and so nothing is told. */
function tellHeights() {
    clearTimeout(netTimer);
    netTimer = 0;
    if (!hasGround || !map.getSource(GROUND) || !map.isSourceLoaded(GROUND)) return;
    lastNet = performance.now();
    const [x, y] = share(map.getCenter());
    const world = 512 * 2 ** map.getZoom();
    const { clientWidth: width, clientHeight: height } = map.getContainer();
    const [across, down] = [width * 0.75 / world, height * 0.9 / world];
    const side = within(Math.ceil(Math.max(width * 1.5, height * 1.8) / MESH), SIDES);
    const all = map.getBounds();
    const [left, top] = share({ lng: all.getWest(), lat: within(all.getNorth(), [-85, 85]) });
    const [right, bottom] = share({ lng: all.getEast(), lat: within(all.getSouth(), [-85, 85]) });
    tell({ kind: 'heights', nets: [net([x - across, y - down, x + across, y + down], side), net([left, top, right, bottom])] });
}

function heightsSoon() { netTimer ||= setTimeout(tellHeights, Math.max(0, 250 - (performance.now() - lastNet))); }

/** Everything on the screen, also with a tilt, for which the engine's own answer is only a guess. */
function fit({ west, south, east, north, closest, across, down }) {
    const [turn, tilt] = [map.getBearing(), map.getPitch()];
    const [left, top] = share({ lng: west, lat: north }), [right, bottom] = share({ lng: east, lat: south });
    const middle = spot((left + right) / 2, (top + bottom) / 2);
    const { clientWidth: width, clientHeight: height } = map.getContainer();
    const corners = [[west, south], [west, north], [east, south], [east, north]];
    const isInside = () => corners.map(corner => map.project(corner))
        .every(({ x, y }) => x >= across - 1 && x <= width - across + 1 && y >= down - 1 && y <= height - down + 1);
    for (let zoom = within(closest - 1, ZOOMS); ; zoom -= 0.125) {
        map.jumpTo({ center: middle, zoom, bearing: turn, pitch: tilt });
        if (zoom <= ZOOMS[0] || isInside()) return;
    }
}

const canvas = () => map.getCanvas();

/** The engine moves the ground under the pointer by itself, so it gets a drag as if it were in its own window. */
function pointer(kind, { x, y, isTurning }) {
    const [button, buttons] = isTurning ? [2, 2] : [0, 1];
    canvas().dispatchEvent(new MouseEvent(kind, { bubbles: true, cancelable: true, view: window, clientX: x, clientY: y,
                                                  button: kind === 'mousemove' ? 0 : button, buttons: kind === 'mouseup' ? 0 : buttons }));
}

/** Quick clicks count from where the last one leads, and none takes back what another began. */
function ease(to, rest = {}) {
    const all = { ...goal, ...to };
    map.easeTo({ ...all, ...rest, duration: 250 });
    goal = map.isMoving() ? all : {};
}

const orders = {
    show: ({ longitude, latitude, zoom }) => map.jumpTo({ center: [longitude, latitude], zoom: within(zoom - 1, ZOOMS) }),
    fit,
    press: at => pointer('mousedown', at),
    move: at => pointer('mousemove', at),
    release: at => pointer('mouseup', at),
    // With the fingers there is no time for a way of its own.
    pinch: ({ by, x, y }) => map.easeTo({ zoom: within(map.getZoom() + by, ZOOMS), around: map.unproject([x, y]), duration: 0 }),
    twist: ({ by }) => map.easeTo({ bearing: map.getBearing() + by, duration: 0 }),
    closer: ({ by, x, y }) => ease({ zoom: within((goal.zoom ?? map.getZoom()) + by, ZOOMS) }, x === undefined ? {} : { around: map.unproject([x, y]) }),
    turn: ({ to }) => ease({ bearing: to }),
    tilt: ({ to }) => ease({ pitch: within(to, TILTS) }),
};

async function start(first) {
    const answer = await fetch('data/style');
    if (!answer.ok) throw new Error('no style');
    style = await answer.json();
    // The pins are placed with the flat projection.
    style.projection = { type: 'mercator' };
    const height = style.terrain ?? Object.entries(style.sources).filter(([, source]) => source.type === 'raster-dem').map(([source]) => ({ source, exaggeration: 1 }))[0];
    if (height && style.sources[height.source]) {
        // The engine draws hill shading and relief best from two sources. Folium asks for each square once.
        style.sources[GROUND] = { ...style.sources[height.source] };
        style.terrain = { ...height, source: GROUND };
        hasGround = true;
    } else delete style.terrain;
    maplibre.setWorkerUrl(new URL('maplibre-gl-worker.mjs', location.href).href);
    map = new maplibre.Map({
        container: 'map', style, attributionControl: false, fadeDuration: 150, maxPitch: TILTS[1], minZoom: ZOOMS[0], maxZoom: ZOOMS[1], maxTileCacheSize: 60,
        center: [first.longitude, first.latitude], zoom: within(first.zoom - 1, ZOOMS),
        bearing: first.turn ?? style.bearing ?? 0, pitch: within(first.tilt ?? style.pitch ?? 0, TILTS),
        dragRotate: { around: 'center', movement: 'linear' }, keyboard: false, scrollZoom: false, boxZoom: false, doubleClickZoom: false, touchZoomRotate: false, touchPitch: false,
    });
    map.on('style.load', () => map.addLayer({ id: MARK, type: 'custom', renderingMode: '3d', render: (_, { defaultProjectionData }) => { matrix = Array.from(defaultProjectionData.mainMatrix); } }));
    map.on('render', tellCamera);
    map.on('moveend', () => { goal = {}; tellCamera(); heightsSoon(); });
    map.on('move', heightsSoon);
    map.on('sourcedata', ({ sourceId }) => { if (sourceId === GROUND) heightsSoon(); });
    map.on('idle', () => {
        tellHeights();
        tellCamera();
        if (!isDrawn) tell({ kind: 'drawn', hasGround });
        isDrawn = true;
    });
    // A square that is missing is no reason to stop. Folium has seen the answer and knows why.
    map.on('error', ({ error }) => { if (!error?.status) tell({ kind: 'trouble', text: String(error?.message ?? error).slice(0, 200) }); });
    canvas().addEventListener('webglcontextlost', () => tell({ kind: 'lost' }));
    if (later) orders.show(later);
}

/** Everything that Folium says comes in here, and it hears that it was heard. */
window.folium = text => {
    const { number, name, ...rest } = JSON.parse(text);
    tell({ kind: 'heard', number });
    if (name === 'begin') start(rest).catch(error => tell({ kind: 'failed', text: String(error?.message ?? error).slice(0, 200) }));
    else if (!map && name === 'show') later = rest;
    else if (map && Object.hasOwn(orders, name)) orders[name](rest);
};
tell({ kind: 'ready' });

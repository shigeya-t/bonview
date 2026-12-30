// OpenGL ES 3.0 renderer for I420 pictures: deinterlaces the fields of interlaced frames, converts to
// RGB with the picture's matrix and range, and letterboxes into the surface.
//
// Planes are single-channel textures, uploaded once per frame. For a field, a first pass makes only
// the missing lines, into textures of half the height; the display shader takes the other lines from
// the frame itself. (Packing four pixels into an RGBA texel would save fetches, but such uploads took
// five times as long on an Adreno 620 driven from a Cortex-A55, and unpacking made the display pass
// three times slower.)
#include <GLES3/gl3.h>
#include <android/log.h>
#include <stdlib.h>
#include "bonview_jni.h"

#define LOG(...) __android_log_print(ANDROID_LOG_WARN, "BonViewGL", __VA_ARGS__)

/// The planes of one frame on the GPU.
typedef struct {
    int64_t id; // 0: empty
    GLuint tex[3];
    int width, height; // allocated size (of the luma)
} Slot;

/// A program that draws the picture into the surface.
typedef struct {
    GLuint program;
    GLint matrix, offset, keep, rows;
} Display;

/// A picture needs its frame and both neighbours; one more so that an upload rarely replaces a
/// texture the GPU is still reading.
enum { SLOTS = 4 };

struct BVRenderer {
    GLuint vao, vbo;
    Display whole, field; // field.program 0: no deinterlacing (frames are shown as they are)
    Slot slots[SLOTS];
    int lastSlot;
    // Deinterlacing: the missing lines go into `made` through `fbo`.
    GLuint deint, fbo;
    GLint uKeep, uTemporal;
    Slot made;
    const Slot *shown; // what bvgl_draw draws
    int keep;          // parity of the lines of `shown` to use, the others coming from `made`; -1: all
    int height, displayWidth;
    int matrix, fullRange;
};

static const char *vertexSource =
    "#version 300 es\n"
    "layout(location = 0) in vec2 pos;\n"
    "layout(location = 1) in vec2 uv;\n"
    "out highp vec2 tc;\n"
    "void main() { gl_Position = vec4(pos, 0.0, 1.0); tc = uv; }\n";

#define FRAGMENT_HEAD \
    "#version 300 es\n" \
    "precision mediump float;\n" \
    "precision mediump sampler2D;\n" \
    "precision highp int;\n"
#define DISPLAY_HEAD FRAGMENT_HEAD \
    "in highp vec2 tc;\n" \
    "uniform sampler2D ty, tu, tv;\n" \
    "uniform mat3 yuv2rgb;\n" \
    "uniform vec3 offset;\n" \
    "out vec4 color;\n" \
    "void show(vec3 yuv) { color = vec4(clamp(yuv2rgb * (yuv - offset), 0.0, 1.0), 1.0); }\n"

static const char *wholeSource =
    DISPLAY_HEAD
    "void main() { show(vec3(texture(ty, tc).r, texture(tu, tc).r, texture(tv, tc).r)); }\n";

// Interpolates between the two lines around the point: one of the field (from the frame, lines of
// parity `keep`), one made by the deinterlacer (my, mu, mv: every other line). Horizontally, and at
// the centre of its line, the texture unit does it. `rows`: lines of the luma and chroma planes (x, z)
// and of the textures with the made ones (y, w).
static const char *fieldSource =
    DISPLAY_HEAD
    "uniform sampler2D my, mu, mv;\n"
    "uniform highp float keep;\n"
    "uniform highp vec4 rows;\n"
    // x: v of the nearest line of the field, y: v of the nearest line made, z: distance to the former
    // (0 to 1), which is the weight of the latter.
    "highp vec3 lines(highp float rows, highp float made) {\n"
    "  highp float y = clamp(tc.y * rows - 0.5, 0.0, rows - 1.0);\n"
    "  highp float k = 2.0 * floor((y - keep) * 0.5 + 0.5) + keep;\n"
    "  highp float m = floor((y + keep) * 0.5);\n"
    "  return vec3((k + 0.5) / rows, (m + 0.5) / made, abs(y - k));\n"
    "}\n"
    "void main() {\n"
    "  highp vec3 l = lines(rows.x, rows.y), c = lines(rows.z, rows.w);\n"
    "  highp vec2 lk = vec2(tc.x, l.x), lm = vec2(tc.x, l.y), ck = vec2(tc.x, c.x), cm = vec2(tc.x, c.y);\n"
    "  show(vec3(mix(texture(ty, lk).r, texture(my, lm).r, l.z),\n"
    "            mix(vec2(texture(tu, ck).r, texture(tv, ck).r), vec2(texture(mu, cm).r, texture(mv, cm).r), c.z)));\n"
    "}\n";

// Motion-adaptive deinterlacing of one plane: makes the lines the field shown lacks. Such a line is,
// where nothing moves, the average of the same line in the fields just before and after
// (`before`, `after`: the frames holding them), and where something moves an interpolation within the
// field: the latter may differ from the former by at most the change seen between the frames around.
// Where the average sticks out from the lines above and below more than its own field explains
// (combing: a movement that happens to look the same two fields apart), that limit is widened.
static const char *deinterlaceSource =
    FRAGMENT_HEAD
    "uniform sampler2D before, after, previous, current, next;\n"
    "uniform int keep;\n"      // parity of the lines of the field shown
    "uniform bool temporal;\n" // the neighbouring frames are there
    "out vec4 color;\n"
    "ivec2 at; int height;\n"
    // The line `d` lines away; past the top or bottom mirrored, which keeps the parity.
    "float px(sampler2D t, int d) {\n"
    "  int y = abs(at.y + d);\n"
    "  if (y >= height) y = 2 * (height - 1) - y;\n"
    "  return texelFetch(t, ivec2(at.x, clamp(y, 0, height - 1)), 0).r;\n"
    "}\n"
    "void main() {\n"
    "  at = ivec2(gl_FragCoord.xy);\n"
    "  at.y = 2 * at.y + 1 - keep;\n"
    "  height = textureSize(current, 0).y;\n"
    "  float up = px(current, -1), down = px(current, 1);\n"
    "  float value = (9.0 * (up + down) - px(current, -3) - px(current, 3)) / 16.0;\n"
    "  if (temporal) {\n"
    "    float a = px(before, 0), b = px(after, 0);\n"
    "    float still = (a + b) * 0.5;\n"
    "    float change = max(abs(a - b), max(abs(px(previous, -1) - up) + abs(px(previous, 1) - down),\n"
    "                                       abs(px(next, -1) - up) + abs(px(next, 1) - down))) * 0.5;\n"
    // Only where there is some change (from half a step of 8 bits, fully from 2.5): still details
    // one line high look the same as combing.
    "    float moving = clamp(change * 127.5 - 0.25, 0.0, 1.0);\n"
    "    if (moving > 0.0) {\n"
    "      float above = (px(before, -2) + px(after, -2)) * 0.5 - up;\n"
    "      float below = (px(before, 2) + px(after, 2)) * 0.5 - down;\n"
    "      float overUp = still - up, overDown = still - down;\n"
    "      float low = min(min(overUp, overDown), max(above, below));\n"
    "      float high = max(max(overUp, overDown), min(above, below));\n"
    "      change = max(change, moving * max(low, -high));\n"
    "    }\n"
    "    value = clamp(value, still - change, still + change);\n"
    "  }\n"
    "  color = vec4(value);\n"
    "}\n";

static GLuint compile(GLenum type, const char *src) {
    GLuint s = glCreateShader(type);
    glShaderSource(s, 1, &src, NULL);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[512];
        glGetShaderInfoLog(s, sizeof log, NULL, log);
        LOG("shader: %s", log);
        glDeleteShader(s);
        return 0;
    }
    return s;
}

/// A linked program, or 0.
static GLuint linkProgram(const char *fragment) {
    GLuint vs = compile(GL_VERTEX_SHADER, vertexSource), fs = compile(GL_FRAGMENT_SHADER, fragment);
    GLuint p = vs && fs ? glCreateProgram() : 0;
    if (p) {
        glAttachShader(p, vs);
        glAttachShader(p, fs);
        glLinkProgram(p);
        GLint ok = 0;
        glGetProgramiv(p, GL_LINK_STATUS, &ok);
        if (!ok) {
            char log[512];
            glGetProgramInfoLog(p, sizeof log, NULL, log);
            LOG("program: %s", log);
            glDeleteProgram(p);
            p = 0;
        }
    }
    glDeleteShader(vs); // 0 is ignored
    glDeleteShader(fs);
    return p;
}

static Display display(const char *fragment) {
    Display d = {linkProgram(fragment), -1, -1, -1, -1};
    if (!d.program) return d;
    static const char *const names[] = {"ty", "tu", "tv", "my", "mu", "mv"};
    glUseProgram(d.program);
    for (int i = 0; i < 6; i++) glUniform1i(glGetUniformLocation(d.program, names[i]), i); // -1 is ignored
    d.matrix = glGetUniformLocation(d.program, "yuv2rgb");
    d.offset = glGetUniformLocation(d.program, "offset");
    d.keep = glGetUniformLocation(d.program, "keep");
    d.rows = glGetUniformLocation(d.program, "rows");
    return d;
}

static void createTextures(Slot *s) {
    glGenTextures(3, s->tex);
    for (int i = 0; i < 3; i++) {
        glBindTexture(GL_TEXTURE_2D, s->tex[i]);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    }
}

BVRenderer *bvgl_create(void) {
    BVRenderer *r = calloc(1, sizeof *r);
    if (!r) return NULL;
    r->whole = display(wholeSource);
    if (!r->whole.program) { free(r); return NULL; }
    r->deint = linkProgram(deinterlaceSource);
    if (r->deint) {
        glUseProgram(r->deint);
        static const char *const names[] = {"before", "after", "previous", "current", "next"};
        for (int i = 0; i < 5; i++) glUniform1i(glGetUniformLocation(r->deint, names[i]), i);
        r->uKeep = glGetUniformLocation(r->deint, "keep");
        r->uTemporal = glGetUniformLocation(r->deint, "temporal");
        glGenFramebuffers(1, &r->fbo);
        r->field = display(fieldSource);
    }

    // A full-surface quad (triangle strip); the viewport does the letterboxing.
    static const GLfloat quad[] = {
        -1, -1, 0, 1,
         1, -1, 1, 1,
        -1,  1, 0, 0,
         1,  1, 1, 0,
    };
    glGenVertexArrays(1, &r->vao);
    glBindVertexArray(r->vao);
    glGenBuffers(1, &r->vbo);
    glBindBuffer(GL_ARRAY_BUFFER, r->vbo);
    glBufferData(GL_ARRAY_BUFFER, sizeof quad, quad, GL_STATIC_DRAW);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), (void *)0);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), (void *)(2 * sizeof(GLfloat)));
    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);

    glActiveTexture(GL_TEXTURE0);
    for (int i = 0; i < SLOTS; i++) createTextures(&r->slots[i]);
    createTextures(&r->made);
    return r;
}

void bvgl_destroy(BVRenderer *r) {
    if (!r) return;
    for (int i = 0; i < SLOTS; i++) glDeleteTextures(3, r->slots[i].tex);
    glDeleteTextures(3, r->made.tex);
    glDeleteFramebuffers(1, &r->fbo);
    glDeleteBuffers(1, &r->vbo);
    glDeleteVertexArrays(1, &r->vao);
    glDeleteProgram(r->whole.program);
    glDeleteProgram(r->field.program); // 0 is ignored
    glDeleteProgram(r->deint);
    free(r);
}

void bvgl_forget(BVRenderer *r) {
    free(r);
}

/// Size of a plane (0 = Y, 1 = U, 2 = V).
static int planeSize(int size, int plane) { return plane ? (size + 1) / 2 : size; }

static bool usable(const BVFrame *f) {
    if (!f || f->width <= 0 || f->height <= 0) return false;
    // GL reads `stride` bytes per row: a shorter one would read past the plane.
    for (int i = 0; i < 3; i++) if (!f->plane[i] || f->stride[i] < planeSize(f->width, i)) return false;
    return true;
}

static Slot *find(BVRenderer *r, int64_t id) {
    for (int i = 0; i < SLOTS; i++) if (id && r->slots[i].id == id) return &r->slots[i];
    return NULL;
}

/// The slot holding `f`, uploading it if needed into one that holds none of the `needed` frames.
static Slot *upload(BVRenderer *r, const BVFrame *f, const int64_t needed[3]) {
    Slot *s = find(r, f->id);
    if (s) return s;
    for (int n = 1; n <= SLOTS && !s; n++) {
        Slot *c = &r->slots[(r->lastSlot + n) % SLOTS];
        if (c->id && (c->id == needed[0] || c->id == needed[1] || c->id == needed[2])) continue;
        s = c;
    }
    if (!s) return NULL; // not reached: SLOTS > 3
    r->lastSlot = (int)(s - r->slots);
    bool allocate = s->width != f->width || s->height != f->height;
    glActiveTexture(GL_TEXTURE0);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    for (int i = 0; i < 3; i++) {
        int w = planeSize(f->width, i), h = planeSize(f->height, i);
        glBindTexture(GL_TEXTURE_2D, s->tex[i]);
        glPixelStorei(GL_UNPACK_ROW_LENGTH, f->stride[i]);
        if (allocate) glTexImage2D(GL_TEXTURE_2D, 0, GL_R8, w, h, 0, GL_RED, GL_UNSIGNED_BYTE, f->plane[i]);
        else glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, w, h, GL_RED, GL_UNSIGNED_BYTE, f->plane[i]);
    }
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    s->id = f->id;
    s->width = f->width;
    s->height = f->height;
    return s;
}

/// Makes the lines that the field of `cur` with parity `keep` lacks, in `r->made`; false if that is not possible.
static bool deinterlace(BVRenderer *r, const Slot *prev, const Slot *cur, const Slot *next, int keep, bool second) {
    if (!r->field.program) return false;
    // The frames holding the other field's lines just before and after this field.
    const Slot *before = second ? cur : prev, *after = second ? next : cur;
    bool temporal = prev && next;
    if (!temporal) before = after = prev = next = cur;
    glBindFramebuffer(GL_FRAMEBUFFER, r->fbo);
    bool ok = true;
    if (r->made.width != cur->width || r->made.height != cur->height) {
        glActiveTexture(GL_TEXTURE0);
        for (int i = 0; i < 3; i++) {
            glBindTexture(GL_TEXTURE_2D, r->made.tex[i]);
            glTexImage2D(GL_TEXTURE_2D, 0, GL_R8, planeSize(cur->width, i), (planeSize(cur->height, i) + 1) / 2, 0,
                         GL_RED, GL_UNSIGNED_BYTE, NULL);
        }
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, r->made.tex[0], 0);
        ok = glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
        r->made.width = ok ? cur->width : 0;
        r->made.height = ok ? cur->height : 0;
    }
    if (ok) {
        glUseProgram(r->deint);
        glUniform1i(r->uKeep, keep);
        glUniform1i(r->uTemporal, temporal);
        const Slot *inputs[] = {before, after, prev, cur, next};
        for (int i = 0; i < 3; i++) {
            for (int t = 0; t < 5; t++) {
                glActiveTexture(GL_TEXTURE0 + (GLenum)t);
                glBindTexture(GL_TEXTURE_2D, inputs[t]->tex[i]);
            }
            glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, r->made.tex[i], 0);
            // Every pixel is written: a tile-based GPU need not load the old ones.
            static const GLenum attachment = GL_COLOR_ATTACHMENT0;
            glInvalidateFramebuffer(GL_FRAMEBUFFER, 1, &attachment);
            glViewport(0, 0, planeSize(cur->width, i), (planeSize(cur->height, i) + 1) / 2);
            glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
        }
    }
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    return ok;
}

void bvgl_show(BVRenderer *r, const BVFrame *cur, const BVFrame *prev, const BVFrame *next, int field, bool second,
               int displayWidth, int matrix, bool fullRange) {
    if (!r || !usable(cur)) return;
    // Neighbours of another size (a new format) don't help.
    if (field == BV_FIELD_NONE || !usable(prev) || prev->width != cur->width || prev->height != cur->height) prev = NULL;
    if (field == BV_FIELD_NONE || !usable(next) || next->width != cur->width || next->height != cur->height) next = NULL;
    if (!prev || !next) prev = next = NULL;
    const int64_t needed[3] = {cur->id, prev ? prev->id : 0, next ? next->id : 0};
    const Slot *p = prev ? upload(r, prev, needed) : NULL;
    const Slot *c = upload(r, cur, needed);
    const Slot *n = next ? upload(r, next, needed) : NULL;
    r->shown = c;
    r->keep = field != BV_FIELD_NONE && deinterlace(r, p, c, n, field, second) ? field : -1;
    r->height = cur->height;
    r->displayWidth = displayWidth > 0 ? displayWidth : cur->width;
    r->matrix = matrix;
    r->fullRange = fullRange;
}

/// Column-major YUV → RGB for the matrix, scaled for video range.
static void conversion(int matrix, int fullRange, GLfloat m[9], GLfloat offset[3]) {
    double kr, kb;
    switch (matrix) {
    case BV_MATRIX_BT709: kr = 0.2126; kb = 0.0722; break;
    case BV_MATRIX_BT2020: kr = 0.2627; kb = 0.0593; break;
    default: kr = 0.299; kb = 0.114; break;
    }
    double kg = 1 - kr - kb;
    double ys = fullRange ? 1.0 : 255.0 / 219.0, cs = fullRange ? 1.0 : 255.0 / 224.0;
    double rv = 2 * (1 - kr) * cs, bu = 2 * (1 - kb) * cs;
    double gu = -bu * kb / kg, gv = -rv * kr / kg;
    // column 0: Y, column 1: U, column 2: V
    m[0] = ys; m[1] = ys; m[2] = ys;
    m[3] = 0;  m[4] = gu; m[5] = bu;
    m[6] = rv; m[7] = gv; m[8] = 0;
    offset[0] = fullRange ? 0 : 16.0 / 255.0;
    offset[1] = 128.0 / 255.0;
    offset[2] = 128.0 / 255.0;
}

void bvgl_draw(BVRenderer *r, int sw, int sh) {
    glViewport(0, 0, sw, sh);
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    if (!r || !r->shown || sw <= 0 || sh <= 0) return;
    // Fit the picture's display shape into the surface.
    double pa = (double)r->displayWidth / r->height, sa = (double)sw / sh;
    int w = sw, h = sh;
    if (pa > sa) h = (int)(sw / pa + 0.5); else w = (int)(sh * pa + 0.5);
    glViewport((sw - w) / 2, (sh - h) / 2, w, h);
    GLfloat m[9], off[3];
    conversion(r->matrix, r->fullRange, m, off);
    bool field = r->keep >= 0;
    const Display *d = field ? &r->field : &r->whole;
    glUseProgram(d->program);
    glUniformMatrix3fv(d->matrix, 1, GL_FALSE, m);
    glUniform3fv(d->offset, 1, off);
    if (field) {
        int luma = r->height, chroma = planeSize(luma, 1);
        glUniform1f(d->keep, (float)r->keep);
        glUniform4f(d->rows, (float)luma, (float)((luma + 1) / 2), (float)chroma, (float)((chroma + 1) / 2));
    }
    for (int i = 0; i < (field ? 6 : 3); i++) {
        glActiveTexture(GL_TEXTURE0 + (GLenum)i);
        glBindTexture(GL_TEXTURE_2D, i < 3 ? r->shown->tex[i] : r->made.tex[i - 3]);
    }
    // The VAO bound in bvgl_create stays bound: the context is this renderer's alone (binding it
    // again every frame only makes the emulator's GL log "set vao to self").
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

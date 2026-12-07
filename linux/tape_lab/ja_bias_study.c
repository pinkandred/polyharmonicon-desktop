/* SR-1 research tool: what does AC bias do to a Jiles-Atherton tape particle ensemble?
 *
 * A tape element passes the record-head gap. It sees the head field H(t) = g(t) * (h_sig + Hb * sin(2 pi fb t)),
 * where g(t) is the gap-field envelope (rises as the element approaches the gap, decays as it leaves the trailing
 * edge). The signal is effectively constant during this passage (microseconds), so the remanence left on the tape
 * is a function of h_sig alone: the anhysteretic-remanence (ARM) transfer curve for that bias amplitude Hb.
 * JA parameters: Chowdhury, DAFx-19 / CHOW Tape defaults (Ms 3.5e5 A/m, a 22e3, alpha 1.6e-3, k 27e3, c 0.17);
 * k is close to Ampex 456's coercivity (25.5 kA/m).
 *
 * Output (stdout, CSV blocks):  bias sweep -> sensitivity, THD3 at several levels, and the transfer curve at the
 * chosen overbias setting. Build: gcc -O2 ja_bias_study.c -o ja -lm
 */
#include <stdio.h>
#include <math.h>
#include <stdlib.h>

static const double Ms = 3.5e5, A = 2.2e4, ALPHA = 1.6e-3, K = 2.7e4, C = 0.17;

static double lang(double x) { return fabs(x) > 1e-4 ? 1.0 / tanh(x) - 1.0 / x : x / 3.0; }
static double dlang(double x) { if (fabs(x) > 1e-4) { double s = sinh(x); return 1.0 / (x * x) - 1.0 / (s * s); } return 1.0 / 3.0; }

/* dM/dt for the JA model (Chowdhury eq. 18) */
static double dmdt(double M, double H, double Hd) {
    double Q = (H + ALPHA * M) / A;
    double Man = Ms * lang(Q);
    double dS = Hd >= 0 ? 1.0 : -1.0;
    double diff = Man - M;
    double dM = ((dS > 0) == (diff > 0)) ? 1.0 : 0.0;
    double den1 = (1 - C) * dS * K - ALPHA * diff;
    double t1 = fabs(den1) > 1e-9 ? (1 - C) * dM * diff / den1 * Hd : 0;
    double t2 = C * Ms / A * Hd * dlang(Q);
    double den = 1 - C * ALPHA * Ms / A * dlang(Q);
    return (t1 + t2) / den;
}

/* One element passing the gap. Returns remanence M after the field has gone. */
static double record_element(double hsig, double Hb, int cycles_decay) {
    const int spc = 64;                             /* integration steps per bias cycle */
    const int up = 4, n_up = up * spc, n_dn = cycles_decay * spc;
    const double dt = 1.0 / spc;                    /* time unit = one bias period */
    double M = 0, t = 0;
    int N = n_up + n_dn + spc;
    double Hprev = 0;
    for (int i = 0; i < N; i++) {
        /* envelope: raised cosine up, raised cosine down, then zero */
        double g0, g1;
        #define ENV(ii) ((ii) < n_up ? 0.5 - 0.5 * cos(M_PI * (ii) / n_up) : ((ii) < n_up + n_dn ? 0.5 + 0.5 * cos(M_PI * ((ii) - n_up) / n_dn) : 0.0))
        g0 = ENV(i); g1 = ENV(i + 1);
        double H0 = g0 * (hsig + Hb * sin(2 * M_PI * t));
        double H1 = g1 * (hsig + Hb * sin(2 * M_PI * (t + dt)));
        double Hm = 0.5 * (H0 + H1);
        double Hd0 = (H1 - Hprev) * 0.5 / dt;       /* dH/dt (per bias period) */
        double Hd = (H1 - H0) / dt;
        /* RK4 over one step, field linearly interpolated */
        double k1 = dmdt(M, H0, i ? Hd0 : Hd);
        double k2 = dmdt(M + 0.5 * dt * k1, Hm, Hd);
        double k3 = dmdt(M + 0.5 * dt * k2, Hm, Hd);
        double k4 = dmdt(M + dt * k3, H1, Hd);
        M += dt / 6 * (k1 + 2 * k2 + 2 * k3 + k4);
        if (!isfinite(M)) return NAN;
        Hprev = H0; t += dt;
    }
    return M;
}

#define NPTS 161
static double curve_h[NPTS], curve_m[NPTS];
static void build_curve(double Hb, double hmax, int cyc) {
    for (int i = 0; i < NPTS; i++) {
        double h = -hmax + 2 * hmax * i / (NPTS - 1);
        curve_h[i] = h; curve_m[i] = record_element(h, Hb, cyc);
    }
    /* enforce odd symmetry (removes tiny numerical asymmetry of starting from M=0 with a sin phase) */
    for (int i = 0; i < NPTS / 2; i++) { double m = 0.5 * (curve_m[NPTS - 1 - i] - curve_m[i]); curve_m[i] = -m; curve_m[NPTS - 1 - i] = m; }
    curve_m[NPTS / 2] = 0;
}
static double interp(double h) {
    double hmax = curve_h[NPTS - 1];
    double p = (h + hmax) / (2 * hmax) * (NPTS - 1);
    if (p <= 0) return curve_m[0];
    if (p >= NPTS - 1) return curve_m[NPTS - 1];
    int i = (int)p; double f = p - i;
    return curve_m[i] + (curve_m[i + 1] - curve_m[i]) * f;
}
/* THD3 (ratio of 3rd harmonic to fundamental) of a sine of peak amplitude amp through the curve */
static double thd3(double amp, double *fund) {
    int n = 4096; double a1 = 0, a3 = 0;
    for (int i = 0; i < n; i++) { double ph = 2 * M_PI * i / n; double y = interp(amp * sin(ph)); a1 += y * sin(ph); a3 += y * sin(3 * ph); }
    a1 *= 2.0 / n; a3 *= 2.0 / n; if (fund) *fund = a1;
    return fabs(a3 / a1);
}

int main(int argc, char **argv) {
    int cyc = argc > 1 ? atoi(argv[1]) : 6;
    const double hmax = argc > 3 ? atof(argv[3]) * 1e3 : 60e3;
    /* 1) bias sweep: small-signal sensitivity and the level where THD3 = 3 % */
    printf("# bias sweep (decay over %d bias cycles)\nHb_kAm,sensitivity,mol3_h_kAm,thd3_at_mol_minus12dB_pct\n", cyc);
    for (double Hb = 0; Hb <= 150e3; Hb += 10e3) {
        build_curve(Hb, hmax, cyc);
        double sens = (interp(1000) - interp(-1000)) / 2000;
        double lo = 100, hi = hmax, mid = 0;
        for (int it = 0; it < 40; it++) { mid = 0.5 * (lo + hi); if (thd3(mid, NULL) > 0.03) hi = mid; else lo = mid; }
        double t12 = thd3(mid * pow(10, -12.5 / 20), NULL);
        printf("%.0f,%.4f,%.1f,%.4f\n", Hb / 1e3, sens, mid / 1e3, 100 * t12);
    }
    /* 2) transfer curve at a chosen bias, normalized: input by the 3%-point, output by its fundamental */
    double Hb = argc > 2 ? atof(argv[2]) * 1e3 : 60e3;
    build_curve(Hb, hmax, cyc);
    printf("# transfer curve at Hb=%.0f kA/m: h_kAm,M_over_Ms\n", Hb / 1e3);
    for (int i = 0; i < NPTS; i += 4) printf("%.2f,%.5f\n", curve_h[i] / 1e3, curve_m[i] / Ms);
    double lo = 100, hi = hmax, mid = 0;
    for (int it = 0; it < 40; it++) { mid = 0.5 * (lo + hi); if (thd3(mid, NULL) > 0.03) hi = mid; else lo = mid; }
    printf("# THD3 vs level re (3%% point - 12.5 dB) [the datasheet 'reference level' spacing]\nlevel_dB,thd3_pct\n");
    for (double L = -6; L <= 16; L += 2) printf("%.0f,%.4f\n", L, 100 * thd3(mid * pow(10, (L - 12.5) / 20), NULL));
    return 0;
}

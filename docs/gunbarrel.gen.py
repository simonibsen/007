#!/usr/bin/env python3
"""Generate the 007 gun-barrel banner SVG.

Original homage to the gun-barrel motif (NOT the film frame): white bore, spiral
rifling swirling in the dark ring around it, floor shadow, and our own generic
suited figure — built with anatomical volume (thick round-jointed limbs + a
curved jacket), not thin primitives."""
import math, os

CX, CY = 168, 150
R_IN, R_OUT = 56, 130
TWIST = math.radians(100)
N_GROOVES = 13
N_PTS = 18
BORE_R = 86

def groove_d():
    pts = []
    for i in range(N_PTS):
        t = i / (N_PTS - 1)
        r = R_IN + (R_OUT - R_IN) * t
        phi = TWIST * t
        pts.append((r * math.sin(phi), -r * math.cos(phi)))
    return "M %.2f,%.2f " % pts[0] + " ".join("L %.2f,%.2f" % p for p in pts[1:])

D = groove_d()
step = 360 // N_GROOVES
grooves = "\n".join('      <path d="%s" transform="rotate(%d)"/>' % (D, a)
                    for a in range(0, 360, step))

# Our own generic suited figure — front-facing, wide athletic stance, both arms
# raised holding a pistol beside the head. Limbs are thick round-capped capsules
# (real volume), the jacket is a curved fill; everything one colour -> a single
# solid silhouette. Not a trace of any photo or specific pose.
FIGURE = '''    <g fill="#0b0b0b" stroke="#0b0b0b" stroke-linejoin="round" stroke-linecap="round">
      <path d="M-2,-49 C-8,-49 -13,-47 -17,-43 C-22,-38 -23,-30 -22,-22 C-21,-13 -19,-3 -18,7 L-15,13 L16,13 L19,7 C20,-3 22,-13 23,-22 C24,-30 23,-38 17,-43 C13,-47 7,-49 1,-49 Z"/>
      <path d="M9,7 L22,37" stroke-width="17"/>
      <path d="M22,37 L33,67" stroke-width="13"/>
      <path d="M-9,7 L-22,37" stroke-width="17"/>
      <path d="M-22,37 L-33,67" stroke-width="13"/>
      <path d="M32,67 L43,71" stroke-width="8"/>
      <path d="M-32,67 L-43,71" stroke-width="8"/>
      <ellipse cx="-5" cy="-58" rx="9.5" ry="10.5"/>
      <path d="M-16,-41 L-18,-52" stroke-width="12"/>
      <path d="M-18,-52 L6,-54" stroke-width="9"/>
      <path d="M17,-41 L20,-52" stroke-width="12"/>
      <path d="M20,-52 L10,-54" stroke-width="9"/>
      <circle cx="9" cy="-54" r="6.5"/>
      <path d="M8,-57 L24,-66 L27,-60 L11,-51 Z"/>
    </g>'''

SVG = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 300" width="900" height="300"
     role="img" aria-label="007 — license to operate. A sandboxed Claude Code agent fleet.">
  <defs>
    <radialGradient id="bore" cx="50%" cy="42%" r="60%">
      <stop offset="0%" stop-color="#ffffff"/>
      <stop offset="70%" stop-color="#f4f5f7"/>
      <stop offset="100%" stop-color="#e1e3e8"/>
    </radialGradient>
    <clipPath id="boreclip"><circle cx="{CX}" cy="{CY}" r="{BORE_R}"/></clipPath>
  </defs>

  <rect width="900" height="300" fill="#0b0b0d"/>

  <!-- barrel: dark disc, spiral rifling in the ring, clean white bore -->
  <g transform="translate({CX},{CY})">
    <circle r="132" fill="#08080a"/>
    <g fill="none" stroke="#e6e7ea" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">
{grooves}
      <animateTransform attributeName="transform" type="rotate" from="0" to="360" dur="24s" repeatCount="indefinite"/>
    </g>
    <circle r="{BORE_R}" fill="url(#bore)"/>
    <circle r="{BORE_R}" fill="none" stroke="#d4d6db" stroke-width="1.5" opacity="0.6"/>
  </g>

  <!-- figure + floor shadow, kept inside the bore -->
  <g clip-path="url(#boreclip)">
    <g transform="translate({CX},{CY})">
      <ellipse cx="0" cy="72" rx="46" ry="9" fill="#14151a" opacity="0.20"/>
{FIGURE}
    </g>
  </g>

  <!-- Wordmark -->
  <g font-family="'Helvetica Neue',Arial,sans-serif">
    <text x="356" y="74"  font-size="19"  font-weight="600" letter-spacing="8" fill="#b11226">LICENSE TO OPERATE</text>
    <text x="352" y="192" font-size="140" font-weight="800" letter-spacing="3" fill="#ececee">007</text>
    <text x="358" y="230" font-size="18"  letter-spacing="0.3" fill="#9a9ba2">A sandboxed Claude Code agent fleet — run</text>
    <text x="358" y="258" font-size="18"  letter-spacing="0.3" fill="#9a9ba2"><tspan font-family="ui-monospace,Menlo,Consolas,monospace" fill="#cfd2d8">--dangerously-skip-permissions</tspan>, safely.</text>
  </g>
</svg>
'''

out = os.path.expanduser("~/src/007/docs/gunbarrel.svg")
with open(out, "w") as f:
    f.write(SVG)
print("wrote", out)

#!/usr/bin/env python3
"""Generate the 007 gun-barrel banner SVG: spiral rifling, a bright bore, and an
original (generic) shooter silhouette — an homage to the motif, not the film asset."""
import math, os

CX, CY = 160, 150
R_IN, R_OUT = 56, 120
TWIST = math.radians(58)   # how far each groove wraps from inner to outer
N_GROOVES = 22
N_PTS = 16

def groove_d():
    pts = []
    for i in range(N_PTS):
        t = i / (N_PTS - 1)
        r = R_IN + (R_OUT - R_IN) * t
        phi = TWIST * t                     # twist grows with radius -> spiral
        pts.append((r * math.sin(phi), -r * math.cos(phi)))
    return "M %.2f,%.2f " % pts[0] + " ".join("L %.2f,%.2f" % p for p in pts[1:])

D = groove_d()
step = 360 // N_GROOVES
grooves = "\n".join(
    '      <path d="%s" transform="rotate(%d)"/>' % (D, a)
    for a in range(0, 360, step)
)

# Original generic shooter silhouette (¾ profile, two-handed stance, facing right),
# a SOLID filled figure so it reads as a silhouette, not a stick figure. Overlapping
# filled shapes in one color merge into a single mass. Clearly our own shape.
FIGURE = '''    <g fill="#0a0a0c">
      <circle cx="-13" cy="-39" r="11"/>                                 <!-- head -->
      <path d="M-25,-30 L-3,-28 L-4,-2 L-7,10 L-20,10 L-23,-4 Z"/>       <!-- torso -->
      <path d="M-8,-30 L27,-25 L33,-18 L-3,-15 Z"/>                      <!-- arms (two-handed) -->
      <path d="M30,-28 L50,-26 L50,-19 L44,-19 L43,-8 L35,-9 L37,-19 L30,-20 Z"/>  <!-- pistol -->
      <path d="M-7,7 L2,8 L20,40 L11,46 L-6,16 Z"/>                      <!-- front leg (braced) -->
      <path d="M-21,7 L-11,8 L-15,45 L-26,44 L-22,10 Z"/>               <!-- back leg -->
    </g>'''

SVG = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 300" width="900" height="300"
     role="img" aria-label="007 — license to operate. A sandboxed Claude Code agent fleet.">
  <defs>
    <radialGradient id="glow" cx="50%" cy="50%" r="50%">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="1"/>
      <stop offset="52%" stop-color="#eef0f5" stop-opacity="0.72"/>
      <stop offset="100%" stop-color="#0b0b0d" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="vig" cx="16%" cy="50%" r="100%">
      <stop offset="52%" stop-color="#0b0b0d" stop-opacity="0"/>
      <stop offset="100%" stop-color="#000000" stop-opacity="0.6"/>
    </radialGradient>
  </defs>

  <rect width="900" height="300" fill="#0b0b0d"/>
  <rect width="900" height="300" fill="url(#vig)"/>

  <!-- Gun-barrel iris: an original homage to the motif, not the film asset. -->
  <g transform="translate({CX},{CY})">
    <circle r="126" fill="none" stroke="#17181d" stroke-width="18"/>
    <circle r="126" fill="none" stroke="#b11226" stroke-width="2.4" opacity="0.85"/>

    <!-- rifling: spiral grooves, slowly turning like a bore -->
    <g fill="none" stroke="#d7d9de" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">
{grooves}
      <animateTransform attributeName="transform" type="rotate" from="0" to="360" dur="22s" repeatCount="indefinite"/>
    </g>

    <circle r="100" fill="none" stroke="#3c3e46" stroke-width="1"/>
    <circle r="74"  fill="none" stroke="#585a63" stroke-width="1"/>
    <circle r="126" fill="none" stroke="#e8e8ea" stroke-width="1.5"/>

    <!-- bright bore + backlit shooter silhouette -->
    <circle r="92" fill="url(#glow)"/>
{FIGURE}
  </g>

  <!-- Wordmark -->
  <g font-family="'Helvetica Neue',Arial,sans-serif">
    <text x="346" y="74"  font-size="19"  font-weight="600" letter-spacing="8" fill="#b11226">LICENSE TO OPERATE</text>
    <text x="342" y="192" font-size="140" font-weight="800" letter-spacing="3" fill="#ececee">007</text>
    <text x="348" y="230" font-size="18"  letter-spacing="0.3" fill="#9a9ba2">A sandboxed Claude Code agent fleet — run</text>
    <text x="348" y="258" font-size="18"  letter-spacing="0.3" fill="#9a9ba2"><tspan font-family="ui-monospace,Menlo,Consolas,monospace" fill="#cfd2d8">--dangerously-skip-permissions</tspan>, safely.</text>
  </g>
</svg>
'''

out = os.path.expanduser("~/src/007/docs/gunbarrel.svg")
with open(out, "w") as f:
    f.write(SVG)
print("wrote", out)

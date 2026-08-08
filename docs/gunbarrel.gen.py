#!/usr/bin/env python3
"""Generate the 007 gun-barrel banner SVG.

An original homage to the gun-barrel motif — NOT the copyrighted film frame:
a clean white bore, spiral rifling swirling in the dark ring around it, a floor
shadow, and our own generic suited-figure silhouette. Machine-generated rifling
geometry; hand-tuned figure."""
import math, os

CX, CY = 168, 150
R_IN, R_OUT = 56, 130      # rifling groove radial span
TWIST = math.radians(100)  # how far each groove wraps (bigger -> more swirl)
N_GROOVES = 13
N_PTS = 18
BORE_R = 86                # clean bright bore covers grooves inside this radius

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

# Our own generic suited figure: front-facing, wide athletic stance, pistol held
# in front. Solid overlapping fills -> one silhouette. Not a trace of any photo.
FIGURE = '''      <circle cx="0" cy="-53" r="9"/>
      <path d="M-19,-40 Q-21,-43 -14,-43 L14,-43 Q21,-43 19,-40 L12,-2 L15,12 L-15,12 L-12,-2 Z"/>
      <path d="M-15,10 L-2,11 L-21,68 L-32,65 Z"/>
      <path d="M2,11 L15,10 L32,65 L21,68 Z"/>
      <path d="M-18,-38 L-11,-37 L-1,-11 L-9,-7 Z"/>
      <path d="M18,-38 L11,-37 L7,-12 L13,-10 Z"/>
      <path d="M-6,-12 L9,-12 L9,-4 L-6,-3 Z"/>
      <path d="M8,-14 L26,-13 L26,-8 L16,-8 L15,3 L9,3 L10,-8 L8,-8 Z"/>'''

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
      <ellipse cx="0" cy="70" rx="50" ry="10" fill="#14151a" opacity="0.22"/>
      <g fill="#0b0b0b">
{FIGURE}
      </g>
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

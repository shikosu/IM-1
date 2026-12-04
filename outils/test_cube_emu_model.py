"""Partie commune des tests du cube : sommets, arêtes et tracé Bresenham (caractères - | / \\) du programme."""
VERTS = [(-64,-64,-64),(64,-64,-64),(64,64,-64),(-64,64,-64),(-64,-64,64),(64,-64,64),(64,64,64),(-64,64,64)]
EDGES = [(0,1),(1,2),(2,3),(3,0),(4,5),(5,6),(6,7),(7,4),(0,4),(1,5),(2,6),(3,7)]

def draw_lines(grid, pts, rows=30):
    for a, b in EDGES:
        x0, y0 = pts[a]; x1, y1 = pts[b]
        dx = abs(x1 - x0); sx = 1 if x0 < x1 else -1
        dy = -abs(y1 - y0); sy = 1 if y0 < y1 else -1
        ady = -dy
        if 5 * ady < dx: ch = 0x2D
        elif 4 * ady >= 5 * dx: ch = 0x7C
        else: ch = 0x5C if sx == sy else 0x2F
        err = dx + dy
        while True:
            if 0 <= x0 < 80 and 0 <= y0 < rows:
                grid[y0][x0] = 0x0A00 | ch
            if x0 == x1 and y0 == y1: break
            e2 = 2 * err
            if e2 >= dy: err += dy; x0 += sx
            if e2 <= dx: err += dx; y0 += sy

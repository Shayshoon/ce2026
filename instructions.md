ML-KEM:

### minimum requirements

- Write the Number Theoretic Transform (NTT) in assembly
- NTT code size limit: 1024 bytes (excluding twiddle factors)
- Write at least two other polynomial functions in assembly
- Each assembly function must achieve speedup over C reference

### evaluation metrics

- NTT: Minimize code size + achieve speedup
- Other functions: Speed (performance improvement over C reference)
- Best grades: Compact NTT with good performance + fast other operations

### hints

- NTT and Keccak are the most critical function for performance
- Consider polynomial multiplication, addition/subtraction operations
- Look at compression/decompression functions for additional speedup
- Profile the code to identify other bottlenecks
- You may want to use a fast Keccak implementation available in the literature (no code size
  constraints)

SHAKE256:

### minimum requirements

- Write the Keccak-f[1600] permutation in assembly
- Permutation (binary) code size limit: 4096 bytes (no round unrolling)
- Must be faster than C reference implementation

### evaluation metrics

- Primary: Speed (performance improvement over C reference)
- Constraint: Must stay under 4,096 byte code size limit
- Best grades: Maximum speed while remaining under code size limit

### hints

- Focus on the Keccak permutation: this is the performance bottleneck
- Consider bit-interleaved representation for efficient rotation operations
- The permutation does not need to be performed in-place
- Avoid unrolling multiple rounds to stay within code size limits

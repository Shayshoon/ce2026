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

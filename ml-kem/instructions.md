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

### Presentation evaluation metrics

- slides - share slides to ntu cool
- part a
- part b
- approach - describe your approach and a concrete challenge
- tricks a - what tricks you used
- tricks b - what tricks you used
- explain
- benchmarks
- metric a - show results of metrics needed for shake256
- metric b - show results of metrics needed for ml-kem
- interpret - interpret metric results, what improved and why?
- plan - approach remaining plan per part, or both parts done
- q1
- q2
- sota - compare against the state of the art (papers...)
- ct - consider time testing or analysis beyond the minimum
- tools - to write code? or in general just use of tools.
- testing - write extra tests for code
- profile - where the cycles go
- discuss board effects (states, code check, qemu...)

### Presentation hints

- Cover both parts A and B.
- Describe how you approached the project and what challenges you faced.
- Describe which tricks from the lecture you have used.
- Present benchmarks and interpret them.
- The benchmark numbers in your presentation are not graded, since you
  can still improve them until the final submission on 12/27.
- If you have not completed the project yet, describe what optimizations
  you are still planning for each part.

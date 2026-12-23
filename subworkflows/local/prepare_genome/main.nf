//
// PREPARE GENOME
//

// Initialize channels based on params or indices that were just built
// Each index is built only when its path is not given

include { BWAMEM3_INDEX } from '../../../modules/nf-core/bwamem3/index/main'
include { SAMTOOLS_FAIDX } from '../../../modules/nf-core/samtools/faidx/main'
include { SAMTOOLS_DICT } from '../../../modules/nf-core/samtools/dict/main'

workflow PREPARE_GENOME {
    take:
    fasta        // channel: [mandatory] fasta
    bwamem3_in   // path: [optional] bwa-mem3 index
    dict_in      // path: [optional] dict
    fasta_fai_in // path: [optional] fasta index

    main:
    versions = channel.empty()

    BWAMEM3_INDEX(fasta.filter { !bwamem3_in }.map { meta, reference ->
        [meta + [fasta_size: reference_size(reference)], reference]
    })
    SAMTOOLS_FAIDX(fasta.filter { !fasta_fai_in }.map { meta, f -> [meta, f, []] }, false)
    SAMTOOLS_DICT(fasta.filter { !dict_in })

    emit:
    bwamem3 = BWAMEM3_INDEX.out.index.collect() // path: bwamem3/*
    dict = SAMTOOLS_DICT.out.dict.collect() // path: genome.fasta.dict
    fasta_fai = SAMTOOLS_FAIDX.out.fai.collect() // path: genome.fasta.fai
    versions // channel: [ versions.yml ]
}

// Index memory scales with the decoded FASTA, not the size of its gzip container.
def reference_size(reference) {
    if (!reference.name.endsWith('.gz')) {
        return reference.size()
    }
    return new java.util.zip.GZIPInputStream(reference.newInputStream()).withCloseable { stream ->
        stream.transferTo(java.io.OutputStream.nullOutputStream())
    }
}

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
    fasta           // channel: [mandatory] fasta
    given_bwamem3   // path: [optional] bwa-mem3 index
    given_dict      // path: [optional] dict
    given_fasta_fai // path: [optional] fasta index

    main:
    versions = channel.empty()

    BWAMEM3_INDEX(fasta.filter { !given_bwamem3 })
    SAMTOOLS_FAIDX(fasta.filter { !given_fasta_fai }.map { meta, f -> [meta, f, []] }, false)
    SAMTOOLS_DICT(fasta.filter { !given_dict })

    emit:
    bwamem3 = BWAMEM3_INDEX.out.index.collect() // path: bwamem3/*
    dict = SAMTOOLS_DICT.out.dict.collect() // path: genome.fasta.dict
    fasta_fai = SAMTOOLS_FAIDX.out.fai.collect() // path: genome.fasta.fai
    versions // channel: [ versions.yml ]
}
